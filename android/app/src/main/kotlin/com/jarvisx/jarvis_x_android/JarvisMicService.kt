package com.jarvisx.jarvis_x_android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Dedicated microphone foreground service (foregroundServiceType="microphone").
 *
 * Separated from dataSync so Android 14/15/16 runtime quotas on dataSync never
 * interfere with active user-initiated voice sessions. Started only from an
 * explicit foreground user interaction.
 */
class JarvisMicService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            isRunning = false
            JarvisEventBus.emit("mic_service", mapOf("running" to false))
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        val label = intent?.getStringExtra(EXTRA_LABEL) ?: "Listening to your command"
        ensureChannel()
        val notification = buildNotification(label)
        val started = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                    } else {
                        0
                    },
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            true
        }.getOrElse { err ->
            isRunning = false
            JarvisEventBus.emit(
                "mic_service",
                mapOf("running" to false, "error" to (err.message ?: "Microphone service blocked by Android")),
            )
            stopSelf()
            false
        }
        if (!started) return START_NOT_STICKY
        isRunning = true
        JarvisEventBus.emit("mic_service", mapOf("running" to true))
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        JarvisEventBus.emit("mic_service", mapOf("running" to false))
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "JARVIS X Voice",
                NotificationManager.IMPORTANCE_LOW,
            )
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(label: String): Notification {
        val stopIntent = Intent(this, JarvisMicService::class.java).apply { action = ACTION_STOP }
        val stopPi = PendingIntent.getService(
            this,
            201,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val openIntent = Intent(this, MainActivity::class.java)
        val openPi = PendingIntent.getActivity(
            this,
            202,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("JARVIS X Microphone")
            .setContentText(label)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentIntent(openPi)
            .setOngoing(true)
            .addAction(
                Notification.Action.Builder(null, "Stop", stopPi).build()
            )
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "jarvis_x_voice_channel"
        private const val NOTIFICATION_ID = 101
        const val ACTION_STOP = "com.jarvisx.jarvis_x_android.STOP_MIC_SERVICE"
        const val EXTRA_LABEL = "label"

        @Volatile
        var isRunning: Boolean = false
            private set

        fun start(context: Context, label: String): Boolean {
            val intent = Intent(context, JarvisMicService::class.java).apply {
                putExtra(EXTRA_LABEL, label)
            }
            return runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            }.getOrDefault(false)
        }

        fun stop(context: Context) {
            if (!isRunning) return
            runCatching {
                val stopIntent = Intent(context, JarvisMicService::class.java).apply {
                    action = ACTION_STOP
                }
                context.startService(stopIntent)
            }.onFailure {
                runCatching { context.stopService(Intent(context, JarvisMicService::class.java)) }
            }
        }
    }
}
