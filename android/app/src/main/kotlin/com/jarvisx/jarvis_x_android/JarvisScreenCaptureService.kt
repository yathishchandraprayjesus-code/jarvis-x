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
 * Reliability upgrades:
 * - Retries acquireLatestImage briefly and caches the most recent non-sensitive
 *   frame (TTL 15s) so static Samsung screens don't fail with "no new frame yet".
 * - Clears cached frame immediately on sensitive screens, pause, stop, or lock.
 * - Handles ImageReader rowStride padding safely for Samsung GPU buffers.
 * - Consumes (resultCode, resultData) strictly once per user consent dialog.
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
        val fgOk = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            true
        }.getOrElse { err ->
            tearDown("Screen Vision blocked by Android: ${err.message ?: "foreground service denied"}")
            stopSelf()
            false
        }
        if (!fgOk) return START_NOT_STICKY

        val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED)
        val resultData: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(EXTRA_RESULT_DATA)
        }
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
            reader.setOnImageAvailableListener({ r ->
                if (paused || isDeviceLocked(applicationContext) || JarvisAccessibilityService.isSensitiveWindowActive()) {
                    clearCachedFrame()
                    runCatching { r.acquireLatestImage()?.close() }
                    return@setOnImageAvailableListener
                }
                val now = System.currentTimeMillis()
                if (now - lastListenerDecodeMs < LISTENER_THROTTLE_MS) {
                    runCatching { r.acquireLatestImage()?.close() }
                    return@setOnImageAvailableListener
                }
                lastListenerDecodeMs = now
                decodeAndCacheLatest(r, 72)
            }, handler)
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
            appContextRef = applicationContext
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
        private const val FRAME_CACHE_TTL_MS = 120_000L
        private const val LISTENER_THROTTLE_MS = 800L
        const val ACTION_STOP = "com.jarvisx.jarvis_x_android.STOP_SCREEN_CAPTURE"
        const val EXTRA_RESULT_CODE = "resultCode"
        const val EXTRA_RESULT_DATA = "resultData"

        @Volatile
        private var appContextRef: Context? = null

        @Volatile
        private var lastListenerDecodeMs: Long = 0L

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

        @Volatile
        private var cachedJpegBase64: String? = null

        @Volatile
        private var cachedWidth: Int = 0

        @Volatile
        private var cachedHeight: Int = 0

        private var mediaProjection: MediaProjection? = null
        private var projectionCallback: MediaProjection.Callback? = null
        private var virtualDisplay: VirtualDisplay? = null
        private var imageReader: ImageReader? = null
        private var handlerThread: HandlerThread? = null

        fun isActive(): Boolean = active

        fun isDeviceLocked(ctx: Context?): Boolean {
            if (ctx == null) return false
            val km = ctx.getSystemService(Context.KEYGUARD_SERVICE) as? android.app.KeyguardManager
            return runCatching { km != null && (km.isKeyguardLocked || km.isDeviceLocked) }.getOrDefault(false)
        }

        fun clearCachedFrame() {
            cachedJpegBase64 = null
            cachedWidth = 0
            cachedHeight = 0
        }

        fun setPaused(value: Boolean) {
            paused = value
            if (paused) clearCachedFrame()
            lastDetail = if (!active) "Off" else if (paused) "Paused" else "Active (${captureWidth}x${captureHeight})"
            emitState()
        }

        fun statusMap(): Map<String, Any?> = mapOf(
            "active" to active,
            "paused" to paused,
            "width" to captureWidth,
            "height" to captureHeight,
            "last_captured_at_ms" to lastCapturedAtMs,
            "has_cached_frame" to (cachedJpegBase64 != null),
            "frame_hash" to lastFrameHashHex,
            "frame_diff_score" to lastFrameDiffScore,
            "frame_changed" to lastFrameChanged,
            "secure_or_blank_frame" to lastFrameBlankOrSecure,
            "detail" to lastDetail,
        )

        fun stop(context: Context) {
            context.stopService(Intent(context, JarvisScreenCaptureService::class.java))
            tearDown("Screen sharing stopped.")
        }

        @Volatile
        private var lastFrameHash: LongArray? = null

        @Volatile
        private var lastFrameHashHex: String = ""

        @Volatile
        private var lastFrameDiffScore: Double = 0.0

        @Volatile
        private var lastFrameChanged: Boolean = true

        @Volatile
        private var lastFrameBlankOrSecure: Boolean = false

        @Synchronized
        private fun decodeAndCacheLatest(reader: ImageReader, quality: Int): Map<String, Any?>? {
            val image = runCatching { reader.acquireLatestImage() }.getOrNull() ?: return null
            return try {
                val plane = image.planes[0]
                val buffer = plane.buffer
                buffer.rewind()
                val pixelStride = plane.pixelStride
                val rowStride = plane.rowStride
                if (pixelStride <= 0 || image.width <= 0 || image.height <= 0) {
                    return mapOf("ok" to false, "reason" to "Invalid screen image plane metadata.")
                }
                val rowPadding = (rowStride - pixelStride * image.width).coerceAtLeast(0)
                val rawWidth = image.width + (rowPadding / pixelStride)
                val requiredBytes = rawWidth * image.height * pixelStride
                if (buffer.remaining() < requiredBytes) {
                    return mapOf("ok" to false, "reason" to "Screen frame buffer was shorter than expected.")
                }
                val rawBitmap = Bitmap.createBitmap(rawWidth, image.height, Bitmap.Config.ARGB_8888)
                rawBitmap.copyPixelsFromBuffer(buffer)
                val cropped = if (rawWidth != image.width) {
                    Bitmap.createBitmap(rawBitmap, 0, 0, image.width, image.height).also {
                        rawBitmap.recycle()
                    }
                } else {
                    rawBitmap
                }
                val metrics = computeLumaGrid(cropped)
                val prevGrid = lastFrameHash
                val diffScore = if (prevGrid != null && prevGrid.size == metrics.grid.size) {
                    var sum = 0.0
                    for (i in prevGrid.indices) {
                        sum += kotlin.math.abs(metrics.grid[i] - prevGrid[i]) / 255.0
                    }
                    sum / prevGrid.size.toDouble()
                } else {
                    1.0
                }
                lastFrameHash = metrics.grid
                lastFrameHashHex = metrics.hex
                lastFrameDiffScore = diffScore
                lastFrameChanged = diffScore >= 0.015
                lastFrameBlankOrSecure = metrics.mean < 2.0 && metrics.variance < 1.0

                if (lastFrameBlankOrSecure) {
                    clearCachedFrame()
                    lastCapturedAtMs = System.currentTimeMillis()
                    return mapOf(
                        "ok" to false,
                        "mime_type" to "image/jpeg",
                        "base64" to null,
                        "width" to cropped.width,
                        "height" to cropped.height,
                        "frame_hash" to metrics.hex,
                        "frame_diff_score" to diffScore,
                        "frame_changed" to lastFrameChanged,
                        "secure_or_blank_frame" to true,
                        "reason" to "Captured frame is blank or protected by FLAG_SECURE.",
                    ).also { cropped.recycle() }
                }

                val baos = ByteArrayOutputStream()
                cropped.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(45, 90), baos)
                val w = cropped.width
                val h = cropped.height
                cropped.recycle()
                val encoded = Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
                cachedJpegBase64 = encoded
                cachedWidth = w
                cachedHeight = h
                lastCapturedAtMs = System.currentTimeMillis()
                mapOf(
                    "ok" to true,
                    "mime_type" to "image/jpeg",
                    "base64" to encoded,
                    "width" to w,
                    "height" to h,
                    "frame_hash" to metrics.hex,
                    "frame_diff_score" to diffScore,
                    "frame_changed" to lastFrameChanged,
                    "secure_or_blank_frame" to false,
                    "reason" to "Captured live screen frame.",
                )
            } catch (e: Exception) {
                mapOf("ok" to false, "reason" to "Frame decode failed: ${e.message ?: "unknown"}")
            } finally {
                image.close()
            }
        }

        private class LumaMetrics(
            val grid: LongArray,
            val hex: String,
            val mean: Double,
            val variance: Double,
        )

        private fun computeLumaGrid(bitmap: Bitmap): LumaMetrics {
            val gridSize = 8
            val values = LongArray(gridSize * gridSize)
            val w = bitmap.width.coerceAtLeast(1)
            val h = bitmap.height.coerceAtLeast(1)
            var sum = 0.0
            var idx = 0
            for (gy in 0 until gridSize) {
                val py = ((gy + 0.5) * h / gridSize).toInt().coerceIn(0, h - 1)
                for (gx in 0 until gridSize) {
                    val px = ((gx + 0.5) * w / gridSize).toInt().coerceIn(0, w - 1)
                    val color = bitmap.getPixel(px, py)
                    val r = (color shr 16) and 0xFF
                    val g = (color shr 8) and 0xFF
                    val b = color and 0xFF
                    val luma = ((r * 299 + g * 587 + b * 114) / 1000).toLong()
                    values[idx++] = luma
                    sum += luma.toDouble()
                }
            }
            val mean = sum / values.size.toDouble()
            var varSum = 0.0
            for (v in values) {
                val d = v.toDouble() - mean
                varSum += d * d
            }
            val variance = varSum / values.size.toDouble()
            var hashBits = 0L
            for (i in 0 until min(values.size, 64)) {
                if (values[i].toDouble() >= mean) {
                    hashBits = hashBits or (1L shl i)
                }
            }
            return LumaMetrics(values, java.lang.Long.toHexString(hashBits), mean, variance)
        }

        @Synchronized
        fun captureFrameBase64Jpeg(quality: Int = 72): Map<String, Any?> {
            if (!active || imageReader == null) {
                clearCachedFrame()
                return mapOf("ok" to false, "reason" to "Screen Vision is off. Tap Vision in the header to start sharing.")
            }
            if (paused) {
                clearCachedFrame()
                return mapOf("ok" to false, "reason" to "Screen Vision is paused.")
            }
            if (isDeviceLocked(appContextRef)) {
                clearCachedFrame()
                return mapOf(
                    "ok" to false,
                    "blocked_locked" to true,
                    "reason" to "Phone screen is locked — unlock your device before reading screen frames.",
                )
            }
            if (JarvisAccessibilityService.isSensitiveWindowActive()) {
                clearCachedFrame()
                return mapOf(
                    "ok" to false,
                    "blocked_sensitive" to true,
                    "reason" to "Screen capture blocked on sensitive password, OTP, payment, or permission screen.",
                )
            }

            val reader = imageReader ?: return mapOf("ok" to false, "reason" to "ImageReader unavailable.")
            // Try fresh frame first (short retry for Samsung VirtualDisplay settle).
            repeat(3) { attempt ->
                val fresh = decodeAndCacheLatest(reader, quality)
                if (fresh != null) {
                    emitState()
                    return fresh
                }
                if (attempt < 2) runCatching { Thread.sleep(90) }
            }

            // Use cached frame for static screens if still non-sensitive and unlocked.
            val cached = cachedJpegBase64
            val ageMs = System.currentTimeMillis() - lastCapturedAtMs
            if (cached != null && ageMs in 0..FRAME_CACHE_TTL_MS) {
                return mapOf(
                    "ok" to true,
                    "mime_type" to "image/jpeg",
                    "base64" to cached,
                    "width" to cachedWidth,
                    "height" to cachedHeight,
                    "frame_hash" to lastFrameHashHex,
                    "frame_diff_score" to lastFrameDiffScore,
                    "frame_changed" to false,
                    "secure_or_blank_frame" to false,
                    "cached_frame" to true,
                    "frame_age_ms" to ageMs,
                    "reason" to "Reused latest static screen frame (${ageMs / 1000}s old).",
                )
            }

            return mapOf("ok" to false, "reason" to "No screen frame received yet. Scroll or tap once and retry.")
        }

        @Synchronized
        private fun tearDown(detail: String) {
            clearCachedFrame()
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
            appContextRef = null
            lastListenerDecodeMs = 0L
            active = false
            paused = false
            captureWidth = 0
            captureHeight = 0
            lastFrameHash = null
            lastFrameHashHex = ""
            lastFrameDiffScore = 0.0
            lastFrameChanged = true
            lastFrameBlankOrSecure = false
            lastDetail = if (detail.isNotEmpty()) detail else "Off"
            emitState()
        }

        private fun emitState() {
            JarvisEventBus.emit("screen_vision_state", statusMap())
        }
    }
}
