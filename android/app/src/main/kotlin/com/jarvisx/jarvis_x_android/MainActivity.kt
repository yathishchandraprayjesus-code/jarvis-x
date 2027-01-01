package com.jarvisx.jarvis_x_android

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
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

    // Dedicated lanes so blocking AI-to-AI waits (up to 45s) never starve SQLite or UI status calls.
    private val dbExecutor = Executors.newSingleThreadExecutor()
    private val ioExecutor = Executors.newFixedThreadPool(4)
    private val automationExecutor = Executors.newSingleThreadExecutor()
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
    private var pendingMediaPickerResult: MethodChannel.Result? = null
    @Volatile
    private var micListenSession = 0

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
        dbExecutor.execute {
            runCatching {
                val hasReminders = db.searchMemories("reminders_v1", 1)
                    .any { (it["content"] as? String)?.contains("\"PENDING\"") == true }
                if (db.getSetting("scheduler_enabled") == "1" ||
                    db.listWebsiteMonitors().isNotEmpty() ||
                    hasReminders
                ) {
                    JarvisJobSchedulerService.schedulePeriodic(applicationContext, 60)
                }
            }
        }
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
                val session = ++micListenSession
                val hasMic = ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.RECORD_AUDIO,
                ) == PackageManager.PERMISSION_GRANTED
                val am = getSystemService(Context.AUDIO_SERVICE) as? android.media.AudioManager
                val inCall = am != null && (am.mode == android.media.AudioManager.MODE_IN_CALL ||
                    am.mode == android.media.AudioManager.MODE_IN_COMMUNICATION)
                val startedFgs = if (hasMic && !inCall) {
                    JarvisMicService.start(this, "Listening")
                } else {
                    false
                }
                voice.startListening(locale) { payload ->
                    if (startedFgs && session == micListenSession) {
                        JarvisMicService.stop(this)
                    }
                    result.success(payload)
                }
            }
            "cancelListening" -> {
                micListenSession++
                JarvisMicService.stop(this)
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
                val hasMic = ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.RECORD_AUDIO,
                ) == PackageManager.PERMISSION_GRANTED
                val ok = hasMic && JarvisMicService.start(this, call.argument<String>("label") ?: "Listening")
                result.success(ok)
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

            // --- Accessibility & Device Automation (isolated serial lane) ---
            "isDeviceLocked" -> {
                val km = getSystemService(Context.KEYGUARD_SERVICE) as? android.app.KeyguardManager
                val locked = runCatching {
                    km != null && (km.isKeyguardLocked || km.isDeviceLocked)
                }.getOrDefault(false)
                result.success(locked)
            }
            "setAutomationPaused" -> {
                JarvisAccessibilityService.automationPaused = call.argument<Boolean>("paused") ?: false
                result.success(true)
            }
            "inspectScreen" -> runAuto(result) { JarvisAccessibilityService.inspectScreen() }
            "detectScreenDialogs" -> runAuto(result) { JarvisAccessibilityService.detectDialogsAndErrors() }
            "accessibilityClickText" -> runAuto(result) {
                JarvisAccessibilityService.clickText(
                    call.argument<String>("text").orEmpty(),
                    call.argument<Boolean>("longClick") ?: false,
                )
            }
            "accessibilityTypeText" -> runAuto(result) {
                JarvisAccessibilityService.typeText(
                    call.argument<String>("target").orEmpty(),
                    call.argument<String>("text").orEmpty(),
                )
            }
            "accessibilityScroll" -> runAuto(result) {
                JarvisAccessibilityService.scroll(call.argument<String>("direction") ?: "forward")
            }
            "accessibilityTapXy" -> runAuto(result) {
                JarvisAccessibilityService.tapXy(
                    (call.argument<Double>("x") ?: -1.0).toFloat(),
                    (call.argument<Double>("y") ?: -1.0).toFloat(),
                )
            }
            "accessibilityNavigate" -> runAuto(result) {
                JarvisAccessibilityService.navigateGlobal(call.argument<String>("action").orEmpty())
            }

            // --- Apps, Muse, Contacts, WhatsApp, External Creative Tools ---
            "discoverInstalledApps" -> runAsync(result) { apps.discoverInstalledApps() }
            "detectMuse" -> runAsync(result) { apps.detectMuse() }
            "launchMuseWorkflow" -> runAsync(result) { apps.launchMuseWorkflow(call.argument<String>("prompt")) }
            "openApp" -> runAsync(result) { apps.openApp(call.argument<String>("name").orEmpty()) }
            "searchWeb" -> runAsync(result) { apps.searchWeb(call.argument<String>("query").orEmpty()) }
            "openHttpsUrl" -> runAsync(result) { apps.openHttpsUrl(call.argument<String>("url").orEmpty()) }
            "playMedia" -> runAsync(result) { apps.playMediaSearch(call.argument<String>("query").orEmpty()) }
            "getLatestProduct" -> runAsync(result) { apps.getLatestProduct() }
            "resolveContacts" -> runAsync(result) { apps.resolveContacts(call.argument<String>("query").orEmpty()) }
            "executeWhatsAppMessage" -> runAuto(result) {
                apps.executeWhatsAppWorkflow(
                    contactName = call.argument<String>("contactName").orEmpty(),
                    phoneNumber = call.argument<String>("phoneNumber").orEmpty(),
                    messageBody = call.argument<String>("body").orEmpty(),
                    autoSendAuthorized = call.argument<Boolean>("autoSendAuthorized") ?: false,
                )
            }
            "openSmsDraft" -> runAsync(result) {
                apps.openSmsDraft(
                    phoneNumber = call.argument<String>("phoneNumber").orEmpty(),
                    contactName = call.argument<String>("contactName").orEmpty(),
                    body = call.argument<String>("body").orEmpty(),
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
                @Suppress("UNCHECKED_CAST")
                val extras = (call.argument<List<String>>("extraMediaFilenames")).orEmpty()
                apps.launchCapCutWorkflow(
                    brief = call.argument<String>("brief").orEmpty(),
                    videoFilename = call.argument<String>("videoFilename"),
                    extraMediaFilenames = extras,
                )
            }
            "launchAdobeExpressWorkflow" -> runAsync(result) {
                apps.launchAdobeExpressWorkflow(
                    brief = call.argument<String>("brief").orEmpty(),
                    productImageName = call.argument<String>("productImageName"),
                )
            }
            "launchSocialPostWorkflow" -> runAsync(result) {
                apps.launchSocialPostWorkflow(
                    platform = call.argument<String>("platform").orEmpty(),
                    caption = call.argument<String>("caption").orEmpty(),
                    mediaFilename = call.argument<String>("mediaFilename"),
                )
            }
            "listWorkspaceAssets" -> runAsync(result) { apps.listWorkspaceAssets() }
            "deleteWorkspaceAsset" -> runAsync(result) {
                apps.deleteWorkspaceAsset(call.argument<String>("filename").orEmpty())
            }
            "pickWorkspaceMedia" -> startMediaPicker(result)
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
                val targetUrl = call.argument<String>("url").orEmpty()
                val res = apps.auditFourthwallStorefront(targetUrl)
                val status = (res["http_status"] as? Number)?.toInt()
                val latency = (res["latency_ms"] as? Number)?.toInt()
                val title = res["site_title"] as? String
                val normalized = targetUrl.trim().trimEnd('/')
                dbExecutor.submit {
                    runCatching {
                        db.listWebsiteMonitors()
                            .filter {
                                val u = (it["url"] as? String)?.trim()?.trimEnd('/').orEmpty()
                                u.equals(normalized, ignoreCase = true)
                            }
                            .forEach { m ->
                                val id = m["id"] as? String ?: return@forEach
                                db.updateWebsiteMonitorResult(id, status, latency, title)
                            }
                    }
                }.get()
                res
            }
            "discoverAiApps" -> runAsync(result) { phoneAi.discoverAndPersistAiApps() }
            "cancelPhoneAiSession" -> {
                phoneAi.cancelActiveSession()
                result.success(true)
            }
            "sendPromptToPhoneAiApp" -> runAuto(result) {
                phoneAi.sendPromptAndCaptureResponse(
                    appKey = call.argument<String>("appKey").orEmpty(),
                    prompt = call.argument<String>("prompt").orEmpty(),
                    waitTimeoutMs = call.argument<Number>("timeoutMs")?.toLong() ?: 28_000L,
                    allowWebFallback = call.argument<Boolean>("allowWebFallback") ?: true,
                )
            }
            "scanRecentExports" -> runAsync(result) {
                apps.scanRecentExports(call.argument<Number>("sinceEpochMs")?.toLong() ?: 0L)
            }
            "fetchProductFromUrl" -> runAsync(result) {
                apps.fetchProductFromUrl(call.argument<String>("url").orEmpty())
            }

            // --- Windows PC Companion (pairing token encrypted in Keystore) ---
            "getPcConfig" -> runDb(result) {
                mapOf(
                    "url" to (db.getSetting("pc_companion_url") ?: ""),
                    "has_token" to keyStore.hasApiKey(SecureKeyStore.SLOT_PC_COMPANION),
                )
            }
            "savePcConfig" -> runDb(result) {
                val url = call.argument<String>("url")?.trim().orEmpty()
                val token = call.argument<String>("token")
                db.putSetting("pc_companion_url", url)
                if (token != null) {
                    keyStore.saveApiKey(SecureKeyStore.SLOT_PC_COMPANION, token)
                }
                mapOf(
                    "ok" to true,
                    "url" to url,
                    "has_token" to keyStore.hasApiKey(SecureKeyStore.SLOT_PC_COMPANION),
                )
            }
            "pcCommand" -> runAsync(result) {
                val url = call.argument<String>("url")?.takeIf { it.isNotBlank() }
                    ?: db.getSetting("pc_companion_url").orEmpty()
                val action = call.argument<String>("action").orEmpty()
                val argsJson = call.argument<String>("argsJson") ?: "{}"
                apps.performPcRequest(url, action, argsJson, keyStore)
            }

            // --- Protected AI Service Status (no manual key entry or secret leakage to Dart) ---
            "getAiConfig" -> result.success(
                mapOf(
                    "configured" to aiBridge.isConfigured(),
                    "mode" to aiBridge.connectionMode(),
                    "model" to (db.getSetting("gemini_active_model") ?: AiHttpBridge.DEFAULT_MODEL),
                )
            )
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

            // --- SQLite DB (jarvis_x_standalone.db, isolated fast lane) ---
            "dbStats" -> runDb(result) { db.getStats() }
            "ensureConversation" -> runDb(result) { db.ensureDefaultConversation() }
            "listMessages" -> runDb(result) {
                db.listMessages(
                    call.argument<String>("conversationId") ?: "conv_main",
                    call.argument<Int>("limit") ?: 80,
                )
            }
            "insertMessage" -> runDb(result) {
                db.insertMessage(
                    call.argument<String>("conversationId") ?: "conv_main",
                    call.argument<String>("role") ?: "user",
                    call.argument<String>("content").orEmpty(),
                )
            }
            "getSetting" -> runDb(result) { db.getSetting(call.argument<String>("key").orEmpty()) }
            "putSetting" -> runDb(result) {
                db.putSetting(call.argument<String>("key").orEmpty(), call.argument<String>("value").orEmpty())
                true
            }
            "saveMemory" -> runDb(result) {
                val keyName = call.argument<String>("keyName").orEmpty()
                val content = call.argument<String>("content").orEmpty()
                val id = db.saveMemory(
                    keyName = keyName,
                    content = content,
                    memoryType = call.argument<String>("memoryType") ?: "general",
                )
                if (keyName == "reminders_v1" && content.contains("\"PENDING\"")) {
                    db.putSetting("scheduler_enabled", "1")
                    runCatching { JarvisJobSchedulerService.schedulePeriodic(applicationContext, 15) }
                }
                id
            }
            "searchMemories" -> runDb(result) {
                db.searchMemories(call.argument<String>("query").orEmpty(), call.argument<Int>("limit") ?: 20)
            }
            "deleteMemory" -> runDb(result) { db.deleteMemory(call.argument<String>("id").orEmpty()) }
            "upsertTask" -> runDb(result) {
                @Suppress("UNCHECKED_CAST")
                db.upsertTask((call.arguments as? Map<String, Any?>) ?: emptyMap())
            }
            "listTasks" -> runDb(result) { db.listTasks(call.argument<Int>("limit") ?: 50) }
            "listNotifications" -> runDb(result) { db.listNotifications(call.argument<Int>("limit") ?: 30) }
            "listAppCapabilities" -> runDb(result) { db.listAppCapabilities() }
            "upsertOvernightQueue" -> runDb(result) {
                db.upsertOvernightQueue(
                    id = call.argument<String>("id").orEmpty(),
                    title = call.argument<String>("title").orEmpty(),
                    objective = call.argument<String>("objective").orEmpty(),
                    status = call.argument<String>("status") ?: "QUEUED",
                    checkpointJson = call.argument<String>("checkpointJson") ?: "{}",
                )
            }
            "listOvernightQueues" -> runDb(result) { db.listOvernightQueues(call.argument<Int>("limit") ?: 30) }
            "upsertProjectContext" -> runDb(result) {
                db.upsertProjectContext(
                    id = call.argument<String>("id").orEmpty(),
                    title = call.argument<String>("title").orEmpty(),
                    summary = call.argument<String>("summary").orEmpty(),
                    designNotes = call.argument<String>("designNotes").orEmpty(),
                    lastDecision = call.argument<String>("lastDecision").orEmpty(),
                    status = call.argument<String>("status") ?: "ACTIVE",
                )
            }
            "listProjectContexts" -> runDb(result) { db.listProjectContexts() }
            "upsertWebsiteMonitor" -> runDb(result) {
                val ok = db.upsertWebsiteMonitor(
                    id = call.argument<String>("id").orEmpty(),
                    label = call.argument<String>("label").orEmpty(),
                    url = call.argument<String>("url").orEmpty(),
                )
                db.putSetting("scheduler_enabled", "1")
                runCatching { JarvisJobSchedulerService.schedulePeriodic(applicationContext, 60) }
                ok
            }
            "listWebsiteMonitors" -> runDb(result) { db.listWebsiteMonitors() }
            "upsertApproval" -> runDb(result) {
                db.upsertApproval(
                    id = call.argument<String>("id").orEmpty(),
                    taskId = call.argument<String>("taskId"),
                    title = call.argument<String>("title").orEmpty(),
                    reason = call.argument<String>("reason").orEmpty(),
                    status = call.argument<String>("status") ?: "PENDING",
                )
                true
            }
            "listResolvedApprovalIds" -> runDb(result) { db.listResolvedApprovalIds() }
            "upsertAutomation" -> runDb(result) {
                db.upsertAutomation(
                    id = call.argument<String>("id").orEmpty(),
                    name = call.argument<String>("name").orEmpty(),
                    triggerType = call.argument<String>("triggerType") ?: "on_resume",
                    command = call.argument<String>("command").orEmpty(),
                    isActive = call.argument<Boolean>("isActive") ?: true,
                )
            }
            "listAutomations" -> runDb(result) { db.listAutomations(call.argument<Int>("limit") ?: 30) }
            "deleteAutomation" -> runDb(result) { db.deleteAutomation(call.argument<String>("id").orEmpty()) }
            "recordAutomationRun" -> runDb(result) {
                db.recordAutomationRun(call.argument<String>("id").orEmpty())
                true
            }
            "insertAuditLog" -> runDb(result) {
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

    private fun startMediaPicker(result: MethodChannel.Result) {
        pendingMediaPickerResult?.success(mapOf("ok" to false, "reason" to "Replaced by a newer media picker request."))
        pendingMediaPickerResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
        }
        runCatching {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_PICK_MEDIA)
        }.onFailure { err ->
            pendingMediaPickerResult = null
            result.success(mapOf("ok" to false, "reason" to "Could not open media picker: ${err.message ?: "unavailable"}"))
        }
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
        if (requestCode == REQ_PICK_MEDIA) {
            val cb = pendingMediaPickerResult
            pendingMediaPickerResult = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                ioExecutor.execute {
                    val imported = apps.importDocumentUri(uri)
                    runOnUiThread { cb?.success(imported) }
                }
            } else {
                cb?.success(mapOf("ok" to false, "cancelled" to true, "reason" to "Media selection cancelled."))
            }
            return
        }
        if (requestCode == REQ_SCREEN_CAPTURE) {
            val cb = pendingProjectionResult
            pendingProjectionResult = null
            if (resultCode == Activity.RESULT_OK && data != null) {
                val svcIntent = Intent(this, JarvisScreenCaptureService::class.java).apply {
                    putExtra(JarvisScreenCaptureService.EXTRA_RESULT_CODE, resultCode)
                    putExtra(JarvisScreenCaptureService.EXTRA_RESULT_DATA, data)
                }
                val launched = runCatching {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(svcIntent)
                    } else {
                        startService(svcIntent)
                    }
                    true
                }.getOrElse { err ->
                    cb?.success(mapOf("active" to false, "detail" to "Could not start Screen Vision: ${err.message ?: "blocked"}"))
                    false
                }
                if (launched) {
                    // Wait up to 1.5s for MediaProjection + VirtualDisplay setup on slower devices.
                    ioExecutor.execute {
                        var waited = 0
                        while (!JarvisScreenCaptureService.isActive() && waited < 1500) {
                            runCatching { Thread.sleep(100) }
                            waited += 100
                        }
                        runOnUiThread { cb?.success(JarvisScreenCaptureService.statusMap()) }
                    }
                }
            } else {
                cb?.success(mapOf("active" to false, "detail" to "Screen sharing was cancelled."))
            }
        }
    }

    private fun runDb(result: MethodChannel.Result, block: () -> Any?) =
        submitOn(dbExecutor, result, block)

    private fun runAuto(result: MethodChannel.Result, block: () -> Any?) =
        submitOn(automationExecutor, result, block)

    private fun runAsync(result: MethodChannel.Result, block: () -> Any?) =
        submitOn(ioExecutor, result, block)

    private fun submitOn(
        executor: java.util.concurrent.ExecutorService,
        result: MethodChannel.Result,
        block: () -> Any?,
    ) {
        executor.execute {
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
        micListenSession++
        runCatching { JarvisMicService.stop(this) }
        phoneAi.cancelActiveSession()
        voice.destroy()
        dbExecutor.shutdownNow()
        ioExecutor.shutdownNow()
        automationExecutor.shutdownNow()
        super.onDestroy()
    }

    companion object {
        private const val METHOD_CHANNEL = "jarvis_x/phone_control"
        private const val EVENT_CHANNEL = "jarvis_x/events"
        private const val REQ_RUNTIME_PERM = 4101
        private const val REQ_SCREEN_CAPTURE = 4102
        private const val REQ_PICK_MEDIA = 4103
    }
}
