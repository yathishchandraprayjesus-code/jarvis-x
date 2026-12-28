package com.jarvisx.jarvis_x_android

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

/**
 * Thread-safe event broadcaster sending real-time voice, screen vision,
 * permission, and accessibility state transitions to Flutter on the main thread.
 */
object JarvisEventBus {
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var sink: EventChannel.EventSink? = null

    fun attach(eventSink: EventChannel.EventSink?) {
        sink = eventSink
    }

    fun emit(type: String, payload: Map<String, Any?> = emptyMap()) {
        val message = HashMap<String, Any?>(payload.size + 2)
        message.putAll(payload)
        message["type"] = type
        message["timestamp_ms"] = System.currentTimeMillis()
        if (Looper.myLooper() == Looper.getMainLooper()) {
            runCatching { sink?.success(message) }
        } else {
            mainHandler.post { runCatching { sink?.success(message) } }
        }
    }
}
