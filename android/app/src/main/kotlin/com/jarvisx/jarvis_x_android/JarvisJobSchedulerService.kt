package com.jarvisx.jarvis_x_android

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.ContextCompat
import org.json.JSONArray
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors

/**
 * Runs scheduled HTTPS website monitor checks and due reminder notifications
 * cleanly via JobScheduler without occupying a dataSync foreground service slot.
 *
 * Honest Android 14+ behavior: notifies the user when a monitored site fails or
 * a reminder becomes due while the app is killed, so opening JARVIS X executes
 * or recovers it (`MISSED_RECOVERED`) without ever claiming background app-UI
 * automation occurred.
 */
class JarvisJobSchedulerService : JobService() {

    private val executor = Executors.newSingleThreadExecutor()

    override fun onStartJob(params: JobParameters?): Boolean {
        executor.execute {
            runCatching {
                checkWebsiteMonitors()
                checkDueReminders()
            }
            jobFinished(params, false)
        }
        return true
    }

    override fun onStopJob(params: JobParameters?): Boolean = true

    override fun onDestroy() {
        executor.shutdownNow()
        super.onDestroy()
    }

    private fun checkWebsiteMonitors() {
        val db = JarvisDatabase.get(applicationContext)
        val monitors = db.listWebsiteMonitors()
        for (m in monitors) {
            val id = m["id"] as? String ?: continue
            val label = (m["label"] as? String).orEmpty().ifBlank { "Website" }
            val urlStr = m["url"] as? String ?: continue
            if (!urlStr.startsWith("https://")) continue
            val startMs = System.currentTimeMillis()
            var conn: HttpURLConnection? = null
            runCatching {
                val c = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 8000
                    readTimeout = 8000
                    instanceFollowRedirects = true
                }
                conn = c
                val code = c.responseCode
                val latency = (System.currentTimeMillis() - startMs).toInt()
                val title = if (code in 200..299) {
                    val body = c.inputStream.bufferedReader().use { it.readText().take(4096) }
                    Regex("<title[^>]*>(.*?)</title>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
                        .find(body)?.groupValues?.getOrNull(1)?.trim()
                } else {
                    null
                }
                db.updateWebsiteMonitorResult(id, code, latency, title)
                if (code >= 400) {
                    val msg = "$label returned HTTP $code."
                    db.insertNotification("Monitor alert: $label", msg, "warning")
                    postBackgroundNotification(8000 + id.hashCode().and(0x0FFF), "JARVIS X Monitor", msg)
                }
            }.onFailure { err ->
                db.updateWebsiteMonitorResult(id, null, null, null)
                val msg = "Could not reach $label (${err.message ?: "network error"})."
                db.insertNotification("Monitor unreachable: $label", msg, "warning")
            }.also {
                runCatching { conn?.disconnect() }
            }
        }
    }

    private fun checkDueReminders() {
        val db = JarvisDatabase.get(applicationContext)
        val rows = db.searchMemories("reminders_v1", 3)
        val raw = rows.firstOrNull { it["key_name"] == "reminders_v1" }?.get("content") as? String ?: return
        val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return
        val nowMs = System.currentTimeMillis()
        val lastNotified = db.getSetting("last_bg_reminder_notified").orEmpty()
        val notifiedSet = lastNotified.split(',').filter { it.isNotBlank() }.toMutableSet()
        var changed = false

        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val status = obj.optString("status")
            if (status != "PENDING" && status != "DEFERRED_LOCKED") continue
            val id = obj.optString("id")
            if (id.isBlank() || id in notifiedSet) continue
            val dueMs = parseIsoUtc(obj.optString("due_at")) ?: continue
            if (nowMs >= dueMs) {
                val title = obj.optString("title", "Scheduled reminder")
                val body = if (obj.optBoolean("requires_unlocked_screen", false)) {
                    "\"$title\" is due — unlock and tap to open JARVIS X and run it."
                } else {
                    "\"$title\" is due — tap to open JARVIS X to complete & verify it."
                }
                db.insertNotification("Reminder due", body, "info")
                postBackgroundNotification(9000 + id.hashCode().and(0x0FFF), "JARVIS X Reminder", body)
                notifiedSet.add(id)
                changed = true
            }
        }
        if (changed) {
            db.putSetting("last_bg_reminder_notified", notifiedSet.toList().takeLast(40).joinToString(","))
        }
    }

    private fun parseIsoUtc(iso: String): Long? {
        if (iso.isBlank()) return null
        val patterns = listOf(
            "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",
            "yyyy-MM-dd'T'HH:mm:ss'Z'",
        )
        for (p in patterns) {
            val fmt = SimpleDateFormat(p, Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }
            val parsed = runCatching { fmt.parse(iso)?.time }.getOrNull()
            if (parsed != null) return parsed
        }
        // Handle Dart's microsecond ISO-8601 strings by stripping fractional digits beyond 3.
        val normalized = iso.replace(Regex("(\\.\\d{3})\\d+Z$"), "$1Z")
        if (normalized != iso) return parseIsoUtc(normalized)
        return null
    }

    private fun postBackgroundNotification(notifId: Int, title: String, text: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val nm = getSystemService(NotificationManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm.getNotificationChannel(CHANNEL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "JARVIS X Background Alerts",
                    NotificationManager.IMPORTANCE_DEFAULT,
                )
            )
        }
        val openIntent = Intent(this, MainActivity::class.java)
        val openPi = PendingIntent.getActivity(
            this,
            notifId,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setSmallIcon(android.R.drawable.ic_popup_reminder)
            .setContentIntent(openPi)
            .setAutoCancel(true)
            .build()
        runCatching { nm.notify(notifId, notification) }
    }

    companion object {
        private const val JOB_ID = 7001
        private const val CHANNEL_ID = "jarvis_x_background_alerts"

        fun schedulePeriodic(context: Context, intervalMinutes: Int = 60): Boolean {
            val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
                ?: return false
            val targetMs = intervalMinutes.coerceAtLeast(15) * 60_000L
            val existing = scheduler.getPendingJob(JOB_ID)
            if (existing != null && existing.intervalMillis <= targetMs) {
                return true
            }
            val info = JobInfo.Builder(
                JOB_ID,
                ComponentName(context, JarvisJobSchedulerService::class.java),
            )
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPersisted(true)
                .setPeriodic(targetMs)
                .build()
            return scheduler.schedule(info) == JobScheduler.RESULT_SUCCESS
        }

        fun cancel(context: Context) {
            val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
            scheduler?.cancel(JOB_ID)
        }
    }
}
