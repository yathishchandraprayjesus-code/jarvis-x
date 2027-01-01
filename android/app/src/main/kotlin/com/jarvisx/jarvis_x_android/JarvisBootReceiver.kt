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
        if (intent.action != Intent.ACTION_BOOT_COMPLETED &&
            intent.action != Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            return
        }
        val appCtx = context.applicationContext
        val db = JarvisDatabase.get(appCtx)
        val hasMonitors = db.listWebsiteMonitors().isNotEmpty()
        val hasPendingReminders = db.searchMemories("reminders_v1", 1)
            .any { (it["content"] as? String)?.contains("\"PENDING\"") == true }
        if (db.getSetting("scheduler_enabled") == "1" || hasMonitors || hasPendingReminders) {
            val interval = if (hasPendingReminders) 15 else 60
            JarvisJobSchedulerService.schedulePeriodic(appCtx, interval)
        }
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            db.putSetting(
                "last_boot_note",
                "Device restarted. Background monitor/reminder checks re-armed (Android 14+ requires foreground start for microphone).",
            )
        }
    }
}
