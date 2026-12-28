package com.jarvisx.jarvis_x_android

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * Runs scheduled HTTPS website monitor checks cleanly via JobScheduler without
 * occupying a dataSync foreground service slot.
 */
class JarvisJobSchedulerService : JobService() {

    private val executor = Executors.newSingleThreadExecutor()

    override fun onStartJob(params: JobParameters?): Boolean {
        executor.execute {
            runCatching { checkWebsiteMonitors() }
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
            val urlStr = m["url"] as? String ?: continue
            if (!urlStr.startsWith("https://")) continue
            val startMs = System.currentTimeMillis()
            runCatching {
                val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 8000
                    readTimeout = 8000
                    instanceFollowRedirects = true
                }
                val code = conn.responseCode
                val latency = (System.currentTimeMillis() - startMs).toInt()
                val title = if (code in 200..299) {
                    val body = conn.inputStream.bufferedReader().use { it.readText().take(4096) }
                    Regex("<title[^>]*>(.*?)</title>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
                        .find(body)?.groupValues?.getOrNull(1)?.trim()
                } else {
                    null
                }
                conn.disconnect()
                db.updateWebsiteMonitorResult(id, code, latency, title)
            }.onFailure {
                db.updateWebsiteMonitorResult(id, null, null, null)
            }
        }
    }

    companion object {
        private const val JOB_ID = 7001

        fun schedulePeriodic(context: Context, intervalMinutes: Int = 60): Boolean {
            val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
                ?: return false
            val info = JobInfo.Builder(
                JOB_ID,
                ComponentName(context, JarvisJobSchedulerService::class.java),
            )
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPersisted(true)
                .setPeriodic(intervalMinutes.coerceAtLeast(15) * 60_000L)
                .build()
            return scheduler.schedule(info) == JobScheduler.RESULT_SUCCESS
        }

        fun cancel(context: Context) {
            val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
            scheduler?.cancel(JOB_ID)
        }
    }
}
