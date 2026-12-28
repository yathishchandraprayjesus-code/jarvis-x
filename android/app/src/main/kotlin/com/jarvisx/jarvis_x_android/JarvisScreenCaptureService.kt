package com.jarvisx.jarvis_x_android

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.util.Base64
import java.io.ByteArrayOutputStream
import kotlin.math.min

/**
 * Android 14+ compliant single-session MediaProjection screen vision service.
 *
 * Key reliability fixes:
 * - Consumes (resultCode, resultData) strictly once per user consent dialog.
 * - Registers MediaProjection.Callback.onStop() so lock-screen or OS revocation
 *   immediately tears down resources and pushes updated state to Flutter UI.
 * - Handles ImageReader rowStride padding safely for Samsung GPU buffers.
 * - Refuses capture automatically on sensitive password/OTP/wallet windows.
 */
class JarvisScreenCaptureService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null || intent.action == ACTION_STOP) {
            tearDown("Screen sharing stopped.")
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        ensureChannel()
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED)
        val resultData: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(EXTRA_RESULT_DATA)
        }
        // Clear consent Intent reference from the start Intent immediately.
        intent.removeExtra(EXTRA_RESULT_DATA)

        if (resultCode != Activity.RESULT_OK || resultData == null) {
            tearDown("Screen sharing consent was not granted.")
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager
        if (mgr == null) {
            tearDown("MediaProjection is unavailable on this device.")
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        return runCatching {
            tearDown("")
            val mp = mgr.getMediaProjection(resultCode, resultData)
                ?: error("getMediaProjection returned null")
            val dm = resources.displayMetrics
            val scale = min(1f, MAX_DIM_PX.toFloat() / maxOf(dm.widthPixels, dm.heightPixels).toFloat())
            val width = ((dm.widthPixels * scale).toInt() and -2).coerceAtLeast(320)
            val height = ((dm.heightPixels * scale).toInt() and -2).coerceAtLeast(320)
            val density = dm.densityDpi

            val thread = HandlerThread("JarvisScreenVisionThread").also { it.start() }
            val handler = Handler(thread.looper)
            val callback = object : MediaProjection.Callback() {
                override fun onStop() {
                    tearDown("Screen sharing ended by Android (locked or stopped).")
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    stopSelf()
                }
            }
            mp.registerCallback(callback, handler)
            val reader = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 2)
            val vd = mp.createVirtualDisplay(
                "JARVIS_X_Screen_Vision",
                width,
                height,
                density,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                reader.surface,
                null,
                handler,
            )

            mediaProjection = mp
            projectionCallback = callback
            imageReader = reader
            virtualDisplay = vd
            handlerThread = thread
            captureWidth = width
            captureHeight = height
            active = true
            paused = false
            lastDetail = "Active (${width}x${height})"
            emitState()
            START_NOT_STICKY
        }.getOrElse { err ->
            tearDown("Screen vision failed: ${err.message ?: "projection error"}")
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            START_NOT_STICKY
        }
    }

    override fun onDestroy() {
        tearDown("Screen sharing stopped.")
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "JARVIS X Screen Vision",
                NotificationManager.IMPORTANCE_LOW,
            )
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val stopIntent = Intent(this, JarvisScreenCaptureService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPi = PendingIntent.getService(
            this,
            301,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val openIntent = Intent(this, MainActivity::class.java)
        val openPi = PendingIntent.getActivity(
            this,
            302,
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
            .setContentTitle("JARVIS X Screen Vision")
            .setContentText("Sharing screen on demand only")
            .setSmallIcon(android.R.drawable.ic_menu_view)
            .setContentIntent(openPi)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Stop", stopPi).build())
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "jarvis_x_screen_vision"
        private const val NOTIFICATION_ID = 102
        private const val MAX_DIM_PX = 960
        const val ACTION_STOP = "com.jarvisx.jarvis_x_android.STOP_SCREEN_CAPTURE"
        const val EXTRA_RESULT_CODE = "resultCode"
        const val EXTRA_RESULT_DATA = "resultData"

        @Volatile
        private var active: Boolean = false

        @Volatile
        private var paused: Boolean = false

        @Volatile
        private var captureWidth: Int = 0

        @Volatile
        private var captureHeight: Int = 0

        @Volatile
        private var lastCapturedAtMs: Long = 0L

        @Volatile
        private var lastDetail: String = "Off"

        private var mediaProjection: MediaProjection? = null
        private var projectionCallback: MediaProjection.Callback? = null
        private var virtualDisplay: VirtualDisplay? = null
        private var imageReader: ImageReader? = null
        private var handlerThread: HandlerThread? = null

        fun isActive(): Boolean = active

        fun setPaused(value: Boolean) {
            paused = value
            lastDetail = if (!active) "Off" else if (paused) "Paused" else "Active (${captureWidth}x${captureHeight})"
            emitState()
        }

        fun statusMap(): Map<String, Any?> = mapOf(
            "active" to active,
            "paused" to paused,
            "width" to captureWidth,
            "height" to captureHeight,
            "last_captured_at_ms" to lastCapturedAtMs,
            "detail" to lastDetail,
        )

        fun stop(context: Context) {
            context.stopService(Intent(context, JarvisScreenCaptureService::class.java))
            tearDown("Screen sharing stopped.")
        }

        @Synchronized
        fun captureFrameBase64Jpeg(quality: Int = 72): Map<String, Any?> {
            if (!active || imageReader == null) {
                return mapOf("ok" to false, "reason" to "Screen Vision is off. Tap Screen Vision to share this session.")
            }
            if (paused) {
                return mapOf("ok" to false, "reason" to "Screen Vision is paused.")
            }
            if (JarvisAccessibilityService.isSensitiveWindowActive()) {
                return mapOf(
                    "ok" to false,
                    "blocked_sensitive" to true,
                    "reason" to "Screen capture blocked on sensitive password, OTP, payment, or permission screen.",
                )
            }
            val reader = imageReader ?: return mapOf("ok" to false, "reason" to "ImageReader unavailable.")
            val image = runCatching { reader.acquireLatestImage() }.getOrNull()
                ?: return mapOf("ok" to false, "reason" to "No new screen frame yet. Scroll or tap once and retry.")
            return try {
                val plane = image.planes[0]
                val buffer = plane.buffer
                val pixelStride = plane.pixelStride
                val rowStride = plane.rowStride
                val rowPadding = rowStride - pixelStride * image.width
                val rawWidth = image.width + if (pixelStride > 0) rowPadding / pixelStride else 0
                val rawBitmap = Bitmap.createBitmap(rawWidth, image.height, Bitmap.Config.ARGB_8888)
                rawBitmap.copyPixelsFromBuffer(buffer)
                val cropped = if (rawWidth != image.width) {
                    Bitmap.createBitmap(rawBitmap, 0, 0, image.width, image.height).also {
                        rawBitmap.recycle()
                    }
                } else {
                    rawBitmap
                }
                val baos = ByteArrayOutputStream()
                cropped.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(45, 90), baos)
                val w = cropped.width
                val h = cropped.height
                cropped.recycle()
                lastCapturedAtMs = System.currentTimeMillis()
                emitState()
                mapOf(
                    "ok" to true,
                    "mime_type" to "image/jpeg",
                    "base64" to Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP),
                    "width" to w,
                    "height" to h,
                )
            } catch (e: Exception) {
                mapOf("ok" to false, "reason" to "Frame decode failed: ${e.message ?: "unknown"}")
            } finally {
                image.close()
            }
        }

        @Synchronized
        private fun tearDown(detail: String) {
            runCatching { virtualDisplay?.release() }
            virtualDisplay = null
            runCatching { imageReader?.close() }
            imageReader = null
            val mp = mediaProjection
            val cb = projectionCallback
            mediaProjection = null
            projectionCallback = null
            if (mp != null) {
                if (cb != null) runCatching { mp.unregisterCallback(cb) }
                runCatching { mp.stop() }
            }
            runCatching { handlerThread?.quitSafely() }
            handlerThread = null
            active = false
            paused = false
            captureWidth = 0
            captureHeight = 0
            if (detail.isNotEmpty()) lastDetail = detail else lastDetail = "Off"
            emitState()
        }

        private fun emitState() {
            JarvisEventBus.emit("screen_vision_state", statusMap())
        }
    }
}
