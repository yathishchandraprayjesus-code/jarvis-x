package com.jarvisx.jarvis_x_android

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import androidx.core.app.ActivityCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Thin FlutterActivity wiring MethodChannel("jarvis_x/phone_control") and
 * EventChannel("jarvis_x/events").
 *
 * Offloads database, HTTP, Accessibility, and MediaStore work onto a worker
 * pool so the Flutter UI thread remains responsive.
 */
class MainActivity : FlutterActivity() {

    private val worker = Executors.newFixedThreadPool(5)
    private lateinit var db: JarvisDatabase
    private lateinit var keyStore: SecureKeyStore
    private lateinit var permissions: PermissionStateMachine
    private lateinit var voice: VoiceController
    private lateinit var apps: CreativeAndAppBridge
    private lateinit var phoneAi: PhoneNativeAiBridge
    private lateinit var aiBridge: AiHttpBridge

    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingPermissionKey: String? = null
    private var pendingProjectionResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        db = JarvisDatabase.get(applicationContext)
        keyStore = SecureKeyStore(applicationContext)
        permissions = PermissionStateMachine(applicationContext)
        voice = VoiceController(applicationContext)
        apps = CreativeAndAppBridge(applicationContext)
        phoneAi = PhoneNativeAiBridge(applicationContext, db, apps)
        aiBridge = AiHttpBridge(keyStore)
        voice.configure(db.getSetting("speech_locale"), db.getSetting("speech_rate")?.toFloatOrNull())
        voice.initTtsIfNeeded()
    }

    override fun onResume() {
        super.onResume()
        JarvisEventBus.emit("permissions_changed", mapOf("permissions" to permissions.snapshot(this)))
        JarvisEventBus.emit("screen_vision_state", JarvisScreenCaptureService.statusMap())
        JarvisEventBus.emit("voice_state", voice.statusSnapshot())
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    JarvisEventBus.attach(events)
                }

                override fun onCancel(arguments: Any?) {
                    JarvisEventBus.attach(null)
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler(::handleMethodCall)
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // --- Permissions (Android 14 / One UI 6 accurate states) ---
            "getPermissionsSnapshot" -> result.success(permissions.snapshot(this))
            "dismissPermissionForSession" -> {
                val key = call.argument<String>("key").orEmpty()
                permissions.dismissForSession(key)
                result.success(true)
            }
            "requestPermission" -> {
                val key = call.argument<String>("key").orEmpty()
                handlePermissionRequest(key, result)
            }
            "openPermissionSettings" -> {
                val key = call.argument<String>("key").orEmpty()
                permissions.openSettingsFor(key, this)
                result.success(true)
            }

            // --- Voice (STT + TTS + AudioFocus) ---
            "getVoiceStatus" -> result.success(voice.statusSnapshot())
            "configureVoice" -> {
                val locale = call.argument<String>("locale")
                val rate = call.argument<Double>("rate")?.toFloat()
                if (!locale.isNullOrBlank()) db.putSetting("speech_locale", locale)
                if (rate != null) db.putSetting("speech_rate", rate.toString())
                voice.configure(locale, rate)
                result.success(voice.statusSnapshot())
            }
            "startListening" -> {
                val locale = call.argument<String>("locale")
                voice.startListening(locale) { payload -> result.success(payload) }
            }
            "cancelListening" -> {
                voice.cancelListening("Cancelled by user.")
                result.success(true)
            }
            "speak" -> {
                val text = call.argument<String>("text").orEmpty()
                val locale = call.argument<String>("locale")
                result.success(voice.speak(text, locale))
            }
            "stopSpeaking" -> {
                voice.stopSpeaking()
                result.success(true)
            }
            "startMicService" -> {
                JarvisMicService.start(this, call.argument<String>("label") ?: "Listening")
                result.success(true)
            }
            "stopMicService" -> {
                JarvisMicService.stop(this)
                result.success(true)
            }

            // --- Screen Vision (single-use MediaProjection) ---
            "getScreenVisionStatus" -> result.success(JarvisScreenCaptureService.statusMap())
            "requestScreenVisionConsent" -> startScreenVisionConsent(result)
            "stopScreenVision" -> {
                JarvisScreenCaptureService.stop(this)
                result.success(JarvisScreenCaptureService.statusMap())
            }
            "setScreenVisionPaused" -> {
                JarvisScreenCaptureService.setPaused(call.argument<Boolean>("paused") ?: false)
                result.success(JarvisScreenCaptureService.statusMap())
            }

            // --- Accessibility & Device Automation ---
            "setAutomationPaused" -> {
                JarvisAccessibilityService.automationPaused = call.argument<Boolean>("paused") ?: false
                result.success(true)
            }
            "inspectScreen" -> runAsync(result) { JarvisAccessibilityService.inspectScreen() }
            "accessibilityClickText" -> runAsync(result) {
                JarvisAccessibilityService.clickText(
                    call.argument<String>("text").orEmpty(),
                    call.argument<Boolean>("longClick") ?: false,
                )
            }
            "accessibilityTypeText" -> runAsync(result) {
                JarvisAccessibilityService.typeText(
                    call.argument<String>("target").orEmpty(),
                    call.argument<String>("text").orEmpty(),
                )
            }
            "accessibilityScroll" -> runAsync(result) {
                JarvisAccessibilityService.scroll(call.argument<String>("direction") ?: "forward")
            }
            "accessibilityTapXy" -> runAsync(result) {
                JarvisAccessibilityService.tapXy(
                    (call.argument<Double>("x") ?: -1.0).toFloat(),
                    (call.argument<Double>("y") ?: -1.0).toFloat(),
                )
            }
            "accessibilityNavigate" -> runAsync(result) {
                JarvisAccessibilityService.navigateGlobal(call.argument<String>("action").orEmpty())
            }

            // --- Apps, Muse, Contacts, WhatsApp, External Creative Tools ---
            "discoverInstalledApps" -> runAsync(result) { apps.discoverInstalledApps() }
            "detectMuse" -> runAsync(result) { apps.detectMuse() }
            "launchMuseWorkflow" -> runAsync(result) { apps.launchMuseWorkflow(call.argument<String>("prompt")) }
            "openApp" -> runAsync(result) { apps.openApp(call.argument<String>("name").orEmpty()) }
            "searchWeb" -> runAsync(result) { apps.searchWeb(call.argument<String>("query").orEmpty()) }
            "playMedia" -> runAsync(result) { apps.playMediaSearch(call.argument<String>("query").orEmpty()) }
            "getLatestProduct" -> runAsync(result) { apps.getLatestProduct() }
            "resolveContacts" -> runAsync(result) { apps.resolveContacts(call.argument<String>("query").orEmpty()) }
            "executeWhatsAppMessage" -> runAsync(result) {
                apps.executeWhatsAppWorkflow(
                    contactName = call.argument<String>("contactName").orEmpty(),
                    phoneNumber = call.argument<String>("phoneNumber").orEmpty(),
                    messageBody = call.argument<String>("body").orEmpty(),
                    autoSendAuthorized = call.argument<Boolean>("autoSendAuthorized") ?: false,
                )
            }
            "launchCanvaWorkflow" -> runAsync(result) {
                apps.launchCanvaWorkflow(
                    brief = call.argument<String>("brief").orEmpty(),
                    productImageName = call.argument<String>("productImageName"),
                )
            }
            "launchGoogleFlowWorkflow" -> runAsync(result) {
                apps.launchGoogleFlowWorkflow(
                    prompt = call.argument<String>("prompt").orEmpty(),
                    customUrl = call.argument<String>("url") ?: db.getSetting("google_flow_url"),
                )
            }
            "launchCapCutWorkflow" -> runAsync(result) {
                apps.launchCapCutWorkflow(
                    brief = call.argument<String>("brief").orEmpty(),
                    videoFilename = call.argument<String>("videoFilename"),
                )
            }
            "launchAdobeExpressWorkflow" -> runAsync(result) {
                apps.launchAdobeExpressWorkflow(
                    brief = call.argument<String>("brief").orEmpty(),
                    productImageName = call.argument<String>("productImageName"),
                )
            }
            "dialContact" -> runAsync(result) {
                apps.dialContact(
                    phoneNumber = call.argument<String>("phoneNumber").orEmpty(),
                    displayName = call.argument<String>("displayName"),
                )
            }
            "controlMedia" -> runAsync(result) {
                apps.controlMedia(call.argument<String>("action").orEmpty())
            }
            "auditFourthwallStorefront" -> runAsync(result) {
                apps.auditFourthwallStorefront(call.argument<String>("url").orEmpty())
            }
            "discoverAiApps" -> runAsync(result) { phoneAi.discoverAndPersistAiApps() }
            "sendPromptToPhoneAiApp" -> runAsync(result) {
                phoneAi.sendPromptAndCaptureResponse(
                    appKey = call.argument<String>("appKey").orEmpty(),
                    prompt = call.argument<String>("prompt").orEmpty(),
                    waitTimeoutMs = call.argument<Number>("timeoutMs")?.toLong() ?: 28_000L,
                )
            }
            "scanRecentExports" -> runAsync(result) {
                apps.scanRecentExports(call.argument<Number>("sinceEpochMs")?.toLong() ?: 0L)
            }
            "fetchProductFromUrl" -> runAsync(result) {
                apps.fetchProductFromUrl(call.argument<String>("url").orEmpty())
            }

            // --- Secure Keystore & AI Proxy (key NEVER returned to Dart) ---
            "getAiConfig" -> result.success(
                mapOf(
                    "has_gemini_key" to keyStore.hasApiKey(SecureKeyStore.SLOT_GEMINI),
                    "model" to (db.getSetting("gemini_active_model") ?: AiHttpBridge.DEFAULT_MODEL),
                )
            )
            "saveGeminiApiKey" -> {
                val raw = call.argument<String>("apiKey").orEmpty()
                val ok = keyStore.saveApiKey(SecureKeyStore.SLOT_GEMINI, raw)
                db.insertAuditLog("ai.key_updated", "owner", if (raw.isBlank()) "cleared" else "updated")
                result.success(mapOf("ok" to ok, "has_gemini_key" to keyStore.hasApiKey(SecureKeyStore.SLOT_GEMINI)))
            }
            "setGeminiModel" -> {
                val model = call.argument<String>("model")?.trim().orEmpty()
                if (model.isNotEmpty()) db.putSetting("gemini_active_model", model)
                result.success(true)
            }
            "aiGenerateWithTools" -> runAsync(result) {
                aiBridge.generateWithTools(
                    model = call.argument<String>("model")
                        ?: db.getSetting("gemini_active_model")
                        ?: AiHttpBridge.DEFAULT_MODEL,
                    systemInstruction = call.argument<String>("systemInstruction").orEmpty(),
                    contentsJson = call.argument<String>("contentsJson") ?: "[]",
                    toolsJson = call.argument<String>("toolsJson") ?: "[]",
                    attachScreenFrame = call.argument<Boolean>("attachScreenFrame") ?: false,
                )
            }

            // --- SQLite DB (jarvis_x_standalone.db, 14 tables preserved) ---
            "dbStats" -> runAsync(result) { db.getStats() }
            "ensureConversation" -> runAsync(result) { db.ensureDefaultConversation() }
            "listMessages" -> runAsync(result) {
                db.listMessages(
                    call.argument<String>("conversationId") ?: "conv_main",
                    call.argument<Int>("limit") ?: 80,
                )
            }
            "insertMessage" -> runAsync(result) {
                db.insertMessage(
                    call.argument<String>("conversationId") ?: "conv_main",
                    call.argument<String>("role") ?: "user",
                    call.argument<String>("content").orEmpty(),
                )
            }
            "getSetting" -> runAsync(result) { db.getSetting(call.argument<String>("key").orEmpty()) }
            "putSetting" -> runAsync(result) {
                db.putSetting(call.argument<String>("key").orEmpty(), call.argument<String>("value").orEmpty())
                true
            }
            "saveMemory" -> runAsync(result) {
                db.saveMemory(
                    keyName = call.argument<String>("keyName").orEmpty(),
                    content = call.argument<String>("content").orEmpty(),
                    memoryType = call.argument<String>("memoryType") ?: "general",
                )
            }
            "searchMemories" -> runAsync(result) {
                db.searchMemories(call.argument<String>("query").orEmpty(), call.argument<Int>("limit") ?: 20)
            }
            "deleteMemory" -> runAsync(result) { db.deleteMemory(call.argument<String>("id").orEmpty()) }
            "upsertTask" -> runAsync(result) {
                @Suppress("UNCHECKED_CAST")
                db.upsertTask((call.arguments as? Map<String, Any?>) ?: emptyMap())
            }
            "listTasks" -> runAsync(result) { db.listTasks(call.argument<Int>("limit") ?: 50) }
            "listNotifications" -> runAsync(result) { db.listNotifications(call.argument<Int>("limit") ?: 30) }
            "listAppCapabilities" -> runAsync(result) { db.listAppCapabilities() }
            "upsertOvernightQueue" -> runAsync(result) {
                db.upsertOvernightQueue(
                    id = call.argument<String>("id").orEmpty(),
                    title = call.argument<String>("title").orEmpty(),
                    objective = call.argument<String>("objective").orEmpty(),
                    status = call.argument<String>("status") ?: "QUEUED",
                    checkpointJson = call.argument<String>("checkpointJson") ?: "{}",
                )
            }
            "listOvernightQueues" -> runAsync(result) { db.listOvernightQueues(call.argument<Int>("limit") ?: 30) }
            "upsertProjectContext" -> runAsync(result) {
                db.upsertProjectContext(
                    id = call.argument<String>("id").orEmpty(),
                    title = call.argument<String>("title").orEmpty(),
                    summary = call.argument<String>("summary").orEmpty(),
                    designNotes = call.argument<String>("designNotes").orEmpty(),
                    lastDecision = call.argument<String>("lastDecision").orEmpty(),
                    status = call.argument<String>("status") ?: "ACTIVE",
                )
            }
            "listProjectContexts" -> runAsync(result) { db.listProjectContexts() }
            "upsertWebsiteMonitor" -> runAsync(result) {
                db.upsertWebsiteMonitor(
                    id = call.argument<String>("id").orEmpty(),
                    label = call.argument<String>("label").orEmpty(),
                    url = call.argument<String>("url").orEmpty(),
                )
            }
            "listWebsiteMonitors" -> runAsync(result) { db.listWebsiteMonitors() }
            "upsertApproval" -> runAsync(result) {
                db.upsertApproval(
                    id = call.argument<String>("id").orEmpty(),
                    taskId = call.argument<String>("taskId"),
                    title = call.argument<String>("title").orEmpty(),
                    reason = call.argument<String>("reason").orEmpty(),
                    status = call.argument<String>("status") ?: "PENDING",
                )
                true
            }
            "listResolvedApprovalIds" -> runAsync(result) { db.listResolvedApprovalIds() }
            "insertAuditLog" -> runAsync(result) {
                db.insertAuditLog(
                    call.argument<String>("action").orEmpty(),
                    call.argument<String>("actor") ?: "orchestrator",
                    call.argument<String>("detail").orEmpty(),
                )
                true
            }

            else -> result.notImplemented()
        }
    }

    private fun handlePermissionRequest(key: String, result: MethodChannel.Result) {
        if (key in listOf("accessibility", "notification_listener", "battery")) {
            permissions.openSettingsFor(key, this)
            result.success(permissions.snapshot(this))
            return
        }
        val perms: Array<String> = when (key) {
            "microphone" -> arrayOf(Manifest.permission.RECORD_AUDIO)
            "contacts" -> arrayOf(Manifest.permission.READ_CONTACTS)
            "camera" -> arrayOf(Manifest.permission.CAMERA)
            "notifications" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                arrayOf(Manifest.permission.POST_NOTIFICATIONS)
            } else {
                emptyArray()
            }
            "media" -> when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE -> arrayOf(
                    Manifest.permission.READ_MEDIA_IMAGES,
                    Manifest.permission.READ_MEDIA_VIDEO,
                    Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
                )
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> arrayOf(
                    Manifest.permission.READ_MEDIA_IMAGES,
                    Manifest.permission.READ_MEDIA_VIDEO,
                )
                else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
            }
            else -> emptyArray()
        }
        if (perms.isEmpty()) {
            result.success(permissions.snapshot(this))
            return
        }
        // Never re-trigger OS dialog if already granted or permanently denied.
        val existing = permissions.snapshot(this).firstOrNull { it["key"] == key }
        val existingState = existing?.get("state")?.toString().orEmpty()
        if (existingState == PermissionStateMachine.STATE_GRANTED) {
            result.success(permissions.snapshot(this))
            return
        }
        if (existingState == PermissionStateMachine.STATE_PERMANENTLY_DENIED) {
            permissions.openSettingsFor(key, this)
            result.success(permissions.snapshot(this))
            return
        }
        pendingPermissionResult?.success(permissions.snapshot(this))
        pendingPermissionResult = result
        pendingPermissionKey = key
        permissions.markRequested(key, perms, existingState)
        ActivityCompat.requestPermissions(this, perms, REQ_RUNTIME_PERM)
    }

    private fun startScreenVisionConsent(result: MethodChannel.Result) {
        if (JarvisScreenCaptureService.isActive()) {
            result.success(JarvisScreenCaptureService.statusMap())
            return
        }
        val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager
        if (mgr == null) {
            result.success(mapOf("active" to false, "detail" to "Screen Vision is unavailable on this device."))
            return
        }
        pendingProjectionResult?.success(JarvisScreenCaptureService.statusMap())
        pendingProjectionResult = result
        @Suppress("DEPRECATION")
        startActivityForResult(mgr.createScreenCaptureIntent(), REQ_SCREEN_CAPTURE)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_RUNTIME_PERM) {
            val cb = pendingPermissionResult
            pendingPermissionResult = null
            pendingPermissionKey = null
            val snap = this.permissions.snapshot(this)
            JarvisEventBus.emit("permissions_changed", mapOf("permissions" to snap))
            cb?.success(snap)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_SCREEN_CAPTURE) {
            val cb = pendingProjectionResult
            pendingProjectionResult = null
            if (resultCode == Activity.RESULT_OK && data != null) {
                val svcIntent = Intent(this, JarvisScreenCaptureService::class.java).apply {
                    putExtra(JarvisScreenCaptureService.EXTRA_RESULT_CODE, resultCode)
                    putExtra(JarvisScreenCaptureService.EXTRA_RESULT_DATA, data)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(svcIntent)
                } else {
                    startService(svcIntent)
                }
                // Give service a brief moment to call startForeground and enter active state.
                worker.execute {
                    Thread.sleep(250)
                    runOnUiThread { cb?.success(JarvisScreenCaptureService.statusMap()) }
                }
            } else {
                cb?.success(mapOf("active" to false, "detail" to "Screen sharing was cancelled."))
            }
        }
    }

    private fun runAsync(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            runCatching(block)
                .onSuccess { value -> runOnUiThread { result.success(value) } }
                .onFailure { err ->
                    runOnUiThread {
                        result.error("NATIVE_ERROR", err.message ?: "Operation failed", null)
                    }
                }
        }
    }

    override fun onDestroy() {
        voice.destroy()
        worker.shutdownNow()
        super.onDestroy()
    }

    companion object {
        private const val METHOD_CHANNEL = "jarvis_x/phone_control"
        private const val EVENT_CHANNEL = "jarvis_x/events"
        private const val REQ_RUNTIME_PERM = 4101
        private const val REQ_SCREEN_CAPTURE = 4102
    }
}
