package com.jarvisx.jarvis_x_android

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * Persists captured notifications directly to SQLite (jarvis_x_standalone.db)
 * instead of an ephemeral in-memory ArrayList that disappears when killed.
 */
class JarvisNotificationService : NotificationListenerService() {

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        if (sbn.packageName == packageName) return
        val extras = sbn.notification?.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        if (title.isEmpty() && text.isEmpty()) return
        // Avoid logging OTP / verification-code bodies directly.
        val combinedLower = "$title $text".lowercase()
        val redactedMessage = if (
            combinedLower.contains("otp") ||
            combinedLower.contains("verification code") ||
            combinedLower.contains("one-time password")
        ) {
            "[Sensitive verification code redacted]"
        } else {
            text
        }
        runCatching {
            JarvisDatabase.get(applicationContext).insertNotification(
                title = "${sbn.packageName.substringAfterLast('.')}: $title".trim(':'),
                message = redactedMessage,
                severity = "info",
            )
        }
    }
}
