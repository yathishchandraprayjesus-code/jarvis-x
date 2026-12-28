package com.jarvisx.jarvis_x_android

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.text.TextUtils
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat

/**
 * Accurate Android 14 (One UI 6) permission state detector.
 *
 * Key fixes over legacy build 29:
 * - Distinguishes PARTIAL_GRANTED media access (READ_MEDIA_VISUAL_USER_SELECTED)
 *   from DENIED so users aren't repeatedly re-prompted.
 * - Distinguishes Accessibility ENABLED_NOT_BOUND from DISABLED.
 * - Tracks asked-once state in SharedPreferences so denied permissions route
 *   cleanly to App Settings instead of nagging loops.
 */
class PermissionStateMachine(private val context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val sessionDismissed = mutableSetOf<String>()

    fun dismissForSession(permissionKey: String) {
        sessionDismissed.add(permissionKey)
    }

    fun isDismissedForSession(permissionKey: String): Boolean = permissionKey in sessionDismissed

    fun markRequested(androidPermissions: Array<String>) {
        val editor = prefs.edit()
        androidPermissions.forEach { editor.putBoolean("asked_$it", true) }
        editor.apply()
    }

    private fun wasAskedBefore(permission: String): Boolean =
        prefs.getBoolean("asked_$permission", false)

    private fun runtimeState(activity: Activity?, permission: String): String {
        val granted = ContextCompat.checkSelfPermission(context, permission) ==
            PackageManager.PERMISSION_GRANTED
        if (granted) return STATE_GRANTED
        if (activity != null && wasAskedBefore(permission)) {
            val shouldShow = ActivityCompat.shouldShowRequestPermissionRationale(activity, permission)
            if (!shouldShow) return STATE_PERMANENTLY_DENIED
        }
        return STATE_DENIED_CAN_ASK
    }

    fun mediaAccessState(activity: Activity?): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val images = ContextCompat.checkSelfPermission(context, Manifest.permission.READ_MEDIA_IMAGES) ==
                PackageManager.PERMISSION_GRANTED
            val video = ContextCompat.checkSelfPermission(context, Manifest.permission.READ_MEDIA_VIDEO) ==
                PackageManager.PERMISSION_GRANTED
            if (images && video) return STATE_GRANTED
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val partial = ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
                ) == PackageManager.PERMISSION_GRANTED
                if (partial || images || video) return STATE_PARTIAL_GRANTED
            } else if (images || video) {
                return STATE_PARTIAL_GRANTED
            }
            return runtimeState(activity, Manifest.permission.READ_MEDIA_IMAGES)
        }
        return runtimeState(activity, Manifest.permission.READ_EXTERNAL_STORAGE)
    }

    fun accessibilityState(): String {
        val settingEnabled = isAccessibilitySettingEnabled()
        val bound = JarvisAccessibilityService.isBound()
        return when {
            settingEnabled && bound -> STATE_ENABLED_BOUND
            settingEnabled && !bound -> STATE_ENABLED_NOT_BOUND
            else -> STATE_DISABLED
        }
    }

    private fun isAccessibilitySettingEnabled(): Boolean {
        val enabled = Settings.Secure.getInt(
            context.contentResolver,
            Settings.Secure.ACCESSIBILITY_ENABLED,
            0,
        )
        if (enabled != 1) return false
        val services = Settings.Secure.getString(
            context.contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ) ?: return false
        val expected = ComponentName(context, JarvisAccessibilityService::class.java).flattenToString()
        val expectedShort = ComponentName(context, JarvisAccessibilityService::class.java).flattenToShortString()
        val splitter = TextUtils.SimpleStringSplitter(':')
        splitter.setString(services)
        while (splitter.hasNext()) {
            val entry = splitter.next()
            if (entry.equals(expected, ignoreCase = true) || entry.equals(expectedShort, ignoreCase = true)) {
                return true
            }
        }
        return false
    }

    fun notificationListenerState(): String {
        val listeners = Settings.Secure.getString(
            context.contentResolver,
            "enabled_notification_listeners",
        ) ?: return STATE_DISABLED
        val expected = ComponentName(context, JarvisNotificationService::class.java).flattenToString()
        return if (listeners.contains(expected, ignoreCase = true)) STATE_GRANTED else STATE_DISABLED
    }

    fun batteryUnrestricted(): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return false
        return runCatching { pm.isIgnoringBatteryOptimizations(context.packageName) }.getOrDefault(false)
    }

    fun snapshot(activity: Activity?): List<Map<String, Any?>> {
        val notifState = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            runtimeState(activity, Manifest.permission.POST_NOTIFICATIONS)
        } else {
            STATE_GRANTED
        }
        val a11y = accessibilityState()
        val media = mediaAccessState(activity)
        val screenState = if (JarvisScreenCaptureService.isActive()) {
            STATE_ACTIVE
        } else {
            STATE_SESSION_CONSENT_REQUIRED
        }
        return listOf(
            mapOf(
                "key" to "microphone",
                "title" to "Microphone",
                "description" to "Needed only when you tap to speak.",
                "state" to runtimeState(activity, Manifest.permission.RECORD_AUDIO),
                "dismissed" to isDismissedForSession("microphone"),
            ),
            mapOf(
                "key" to "accessibility",
                "title" to "Device Control",
                "description" to when (a11y) {
                    STATE_ENABLED_NOT_BOUND ->
                        "Turned on in Settings, waiting for Android to reconnect. Toggle off and back on once."
                    STATE_ENABLED_BOUND ->
                        "Active for reading labels, tapping, typing, and scrolling."
                    else ->
                        "On One UI 6 sideloaded apps: open App Info -> menu (⋮) -> Allow restricted settings, then enable JARVIS X in Accessibility."
                },
                "state" to a11y,
                "dismissed" to isDismissedForSession("accessibility"),
            ),
            mapOf(
                "key" to "screen_vision",
                "title" to "Screen Vision",
                "description" to "Android requires one tap to approve each sharing session. Stops automatically when the screen locks.",
                "state" to screenState,
                "dismissed" to false,
            ),
            mapOf(
                "key" to "media",
                "title" to "Photos & Videos",
                "description" to if (media == STATE_PARTIAL_GRANTED) {
                    "Partial access granted. Full access lets JARVIS detect new Canva/Flow/CapCut exports automatically."
                } else {
                    "Used to stage real product photos and verify newly exported media."
                },
                "state" to media,
                "dismissed" to isDismissedForSession("media"),
            ),
            mapOf(
                "key" to "contacts",
                "title" to "Contacts",
                "description" to "Resolves English and Telugu contact names for WhatsApp workflows.",
                "state" to runtimeState(activity, Manifest.permission.READ_CONTACTS),
                "dismissed" to isDismissedForSession("contacts"),
            ),
            mapOf(
                "key" to "notifications",
                "title" to "Notifications",
                "description" to "Shows active listening and task progress notifications.",
                "state" to notifState,
                "dismissed" to isDismissedForSession("notifications"),
            ),
            mapOf(
                "key" to "notification_listener",
                "title" to "Read App Alerts",
                "description" to "Optional: saves recent notifications locally so JARVIS can summarize them.",
                "state" to notificationListenerState(),
                "dismissed" to isDismissedForSession("notification_listener"),
            ),
            mapOf(
                "key" to "battery",
                "title" to "Background Reliability",
                "description" to "Samsung One UI 6 sleeps background apps unless set to Unrestricted.",
                "state" to if (batteryUnrestricted()) STATE_GRANTED else STATE_OPTIMIZED,
                "dismissed" to isDismissedForSession("battery"),
            ),
        )
    }

    fun openSettingsFor(key: String, activity: Activity) {
        val intent = when (key) {
            "accessibility" -> Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
            "notification_listener" -> Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
            "battery" -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            else -> Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", activity.packageName, null),
            )
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        runCatching { activity.startActivity(intent) }
    }

    companion object {
        private const val PREFS_NAME = "jarvis_x_permission_tracking"

        const val STATE_GRANTED = "GRANTED"
        const val STATE_PARTIAL_GRANTED = "PARTIAL_GRANTED"
        const val STATE_DENIED_CAN_ASK = "DENIED_CAN_ASK"
        const val STATE_PERMANENTLY_DENIED = "PERMANENTLY_DENIED"
        const val STATE_ENABLED_BOUND = "ENABLED_BOUND"
        const val STATE_ENABLED_NOT_BOUND = "ENABLED_NOT_BOUND"
        const val STATE_DISABLED = "DISABLED"
        const val STATE_ACTIVE = "ACTIVE"
        const val STATE_SESSION_CONSENT_REQUIRED = "SESSION_CONSENT_REQUIRED"
        const val STATE_OPTIMIZED = "OPTIMIZED"
    }
}
