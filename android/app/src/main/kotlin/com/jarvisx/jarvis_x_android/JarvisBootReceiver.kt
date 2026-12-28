package com.jarvisx.jarvis_x_android

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Restores JobScheduler monitor tasks after reboot without attempting illegal
 * Android 14+ background microphone foreground service launches.
 */
class JarvisBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        val db = JarvisDatabase.get(context.applicationContext)
        if (db.getSetting("scheduler_enabled") == "1") {
            JarvisJobSchedulerService.schedulePeriodic(context.applicationContext, 60)
        }
        db.putSetting(
            "last_boot_note",
            "Device restarted. Tap the mic in JARVIS X when ready (Android 14+ requires foreground start for microphone).",
        )
    }
}
