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
 * Accurate Android 14 (One UI 6) permission & authorization state tracker.
 *
 * Key guarantees:
 * - Tracks the last observed state per permission so unchanged missing or
 *   denied permissions are NOT repeatedly re-prompted.
 * - Distinguishes PARTIAL_GRANTED media access, ENABLED_NOT_BOUND Accessibility,
 *   PERMANENTLY_DENIED, RESTRICTED/OPTIMIZED, and SESSION_CONSENT_REQUIRED.
 * - Categorizes every item into bucket: "granted" | "missing" | "restricted".
 */
class PermissionStateMachine(private val context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val sessionDismissed = mutableSetOf<String>()

    fun dismissForSession(permissionKey: String) {
        sessionDismissed.add(permissionKey)
    }

    fun isDismissedForSession(permissionKey: String): Boolean = permissionKey in sessionDismissed

    fun markRequested(key: String, androidPermissions: Array<String>, stateAtRequest: String) {
        val editor = prefs.edit()
        androidPermissions.forEach { editor.putBoolean("asked_$it", true) }
        editor.putString("last_prompted_state_$key", stateAtRequest)
        editor.putLong("last_prompted_at_$key", System.currentTimeMillis())
        editor.apply()
    }

    /** Returns false when permission is already granted, permanently denied, dismissed, or unchanged since last prompt. */
    fun shouldAutoPrompt(activity: Activity?, key: String, currentState: String): Boolean {
        if (currentState == STATE_GRANTED ||
            currentState == STATE_PARTIAL_GRANTED ||
            currentState == STATE_ENABLED_BOUND ||
            currentState == STATE_ACTIVE
        ) {
            return false
        }
        if (currentState == STATE_PERMANENTLY_DENIED) return false
        if (isDismissedForSession(key)) return false
        val lastState = prefs.getString("last_prompted_state_$key", null)
        if (lastState != null && lastState == currentState) {
            return false
        }
        return true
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
        val cn = ComponentName(context, JarvisNotificationService::class.java)
        val expectedFull = cn.flattenToString()
        val expectedShort = cn.flattenToShortString()
        val splitter = TextUtils.SimpleStringSplitter(':')
        splitter.setString(listeners)
        while (splitter.hasNext()) {
            val entry = splitter.next()
            if (entry.equals(expectedFull, ignoreCase = true) ||
                entry.equals(expectedShort, ignoreCase = true)
            ) {
                return STATE_GRANTED
            }
        }
        return STATE_DISABLED
    }

    fun batteryUnrestricted(): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return false
        return runCatching { pm.isIgnoringBatteryOptimizations(context.packageName) }.getOrDefault(false)
    }

    private fun bucketFor(state: String): String = when (state) {
        STATE_GRANTED, STATE_ENABLED_BOUND, STATE_ACTIVE -> BUCKET_GRANTED
        STATE_PARTIAL_GRANTED, STATE_ENABLED_NOT_BOUND, STATE_PERMANENTLY_DENIED, STATE_OPTIMIZED -> BUCKET_RESTRICTED
        else -> BUCKET_MISSING
    }

    fun snapshot(activity: Activity?): List<Map<String, Any?>> {
        val notifState = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            runtimeState(activity, Manifest.permission.POST_NOTIFICATIONS)
        } else {
            STATE_GRANTED
        }
        val micState = runtimeState(activity, Manifest.permission.RECORD_AUDIO)
        val a11yState = accessibilityState()
        val mediaState = mediaAccessState(activity)
        val contactsState = runtimeState(activity, Manifest.permission.READ_CONTACTS)
        val cameraState = runtimeState(activity, Manifest.permission.CAMERA)
        val notifListenerState = notificationListenerState()
        val batteryState = if (batteryUnrestricted()) STATE_GRANTED else STATE_OPTIMIZED
        val screenState = if (JarvisScreenCaptureService.isActive()) {
            STATE_ACTIVE
        } else {
            STATE_SESSION_CONSENT_REQUIRED
        }

        fun entry(key: String, title: String, desc: String, state: String, settingsHint: String) = mapOf(
            "key" to key,
            "title" to title,
            "description" to desc,
            "state" to state,
            "bucket" to bucketFor(state),
            "dismissed" to isDismissedForSession(key),
            "settings_hint" to settingsHint,
            "can_auto_prompt" to shouldAutoPrompt(activity, key, state),
        )

        return listOf(
            entry(
                "microphone",
                "Microphone",
                "Used only when you tap to speak.",
                micState,
                "App Info -> Permissions -> Microphone",
            ),
            entry(
                "accessibility",
                "Device Control",
                when (a11yState) {
                    STATE_ENABLED_NOT_BOUND ->
                        "Enabled in Settings, waiting for Android to reconnect. Toggle JARVIS X off and back on once."
                    STATE_ENABLED_BOUND ->
                        "Active for reading labels, tapping, typing, and scrolling."
                    else ->
                        "On One UI 6 sideloaded apps: App Info -> ⋮ -> Allow restricted settings, then enable in Accessibility."
                },
                a11yState,
                "Settings -> Accessibility -> Installed apps -> JARVIS X",
            ),
            entry(
                "screen_vision",
                "Screen Vision",
                "Android requires one approval tap per sharing session; stops automatically on screen lock.",
                screenState,
                "Tap Vision in the header to start a session",
            ),
            entry(
                "media",
                "Photos & Videos",
                if (mediaState == STATE_PARTIAL_GRANTED) {
                    "Partial access enabled. Full access detects new Canva, Flow, and CapCut exports automatically."
                } else {
                    "Stages real product photos and verifies newly exported files."
                },
                mediaState,
                "App Info -> Permissions -> Photos and videos",
            ),
            entry(
                "contacts",
                "Contacts",
                "Looks up English and Telugu contact names for WhatsApp workflows.",
                contactsState,
                "App Info -> Permissions -> Contacts",
            ),
            entry(
                "camera",
                "Camera",
                "Optional: available for future explicit camera workflows.",
                cameraState,
                "App Info -> Permissions -> Camera",
            ),
            entry(
                "notifications",
                "Notifications",
                "Displays active voice and background task updates.",
                notifState,
                "App Info -> Notifications",
            ),
            entry(
                "notification_listener",
                "Read App Alerts",
                "Optional: saves recent notifications locally (OTP codes redacted).",
                notifListenerState,
                "Settings -> Device & app notifications -> JARVIS X",
            ),
            entry(
                "battery",
                "Background Reliability",
                if (batteryState == STATE_GRANTED) {
                    "Unrestricted on Samsung One UI 6."
                } else {
                    "One UI 6 may pause background tasks until set to Unrestricted."
                },
                batteryState,
                "App Info -> Battery -> Unrestricted",
            ),
        )
    }

    fun openSettingsFor(key: String, activity: Activity) {
        val intent = when (key) {
            "accessibility" -> Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
            "notification_listener" -> Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
            "battery" -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            "app_info" -> Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", activity.packageName, null),
            )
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

        const val BUCKET_GRANTED = "granted"
        const val BUCKET_MISSING = "missing"
        const val BUCKET_RESTRICTED = "restricted"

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
