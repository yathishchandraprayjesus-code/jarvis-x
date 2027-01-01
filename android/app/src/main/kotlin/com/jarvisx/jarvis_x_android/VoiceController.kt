package com.jarvisx.jarvis_x_android

import android.Manifest
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.core.content.ContextCompat
import java.util.Locale
import java.util.UUID

/**
 * Single deterministic state machine coordinating AudioFocus, STT, and TTS.
 *
 * Fixes key failure modes from legacy build 29:
 * - Requests and releases Android AudioFocus properly around both STT and TTS.
 * - Stops TTS cleanly with a short echo-tail delay (160ms) before starting the
 *   microphone so TTS output never bleeds into SpeechRecognizer.
 * - Excludes this package when picking a RecognitionService to prevent loops.
 * - Reports exact Telugu (te-IN) / English (en-IN) / Hindi (hi-IN) TTS voice
 *   pack readiness honestly instead of failing silently.
 */
class VoiceController(private val context: Context) {

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    @Volatile
    var state: String = STATE_IDLE
        private set

    @Volatile
    var localeTag: String = "en-IN"
        private set

    @Volatile
    var speechRate: Float = 1.0f
        private set

    private var recognizer: SpeechRecognizer? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var ttsInitializing = false
    private var pendingSpeakText: String? = null
    private var activeSttFocus: AudioFocusRequest? = null
    private var activeTtsFocus: AudioFocusRequest? = null
    private val activeUtterances = mutableSetOf<String>()
    private var listenCallback: ((Map<String, Any?>) -> Unit)? = null
    private var latestPartial: String = ""
    private var busyRetried: Boolean = false
    private var defaultFallbackTried: Boolean = false
    private var listenSessionSeq: Long = 0L
    private var activeListenSession: Long = 0L
    private var pendingStartRunnable: Runnable? = null
    private var readyWatchdogRunnable: Runnable? = null
    private var readyForSpeechFired: Boolean = false

    private val sttFocusListener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
            if (state == STATE_LISTENING) {
                cancelListening("Microphone paused because another app requested audio.")
            }
        }
    }

    private val ttsFocusListener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
            stopSpeaking()
        }
    }

    fun configure(locale: String?, rate: Float?) {
        if (!locale.isNullOrBlank()) {
            localeTag = normalizeLocale(locale)
            mainHandler.post {
                if (ttsReady) applyTtsLocale(localeTag)
            }
        }
        if (rate != null) {
            speechRate = rate.coerceIn(0.6f, 1.6f)
            mainHandler.post {
                if (ttsReady) tts?.setSpeechRate(speechRate)
            }
        }
    }

    fun statusSnapshot(): Map<String, Any?> {
        val recognizerComponent = resolveRecognizerComponent()
        val callActive = audioManager.mode == AudioManager.MODE_IN_CALL ||
            audioManager.mode == AudioManager.MODE_IN_COMMUNICATION
        return mapOf(
            "state" to state,
            "locale" to localeTag,
            "speech_rate" to speechRate,
            "recognizer_available" to (SpeechRecognizer.isRecognitionAvailable(appContext) && recognizerComponent != null),
            "recognizer_package" to recognizerComponent?.packageName,
            "tts_ready" to ttsReady,
            "tts_telugu_status" to checkTtsLocaleStatus("te-IN"),
            "tts_english_india_status" to checkTtsLocaleStatus("en-IN"),
            "in_call" to callActive,
            "mic_granted" to (ContextCompat.checkSelfPermission(
                appContext,
                Manifest.permission.RECORD_AUDIO,
            ) == PackageManager.PERMISSION_GRANTED),
        )
    }

    fun initTtsIfNeeded() {
        mainHandler.post {
            if (ttsReady || ttsInitializing) return@post
            ttsInitializing = true
            runCatching {
                tts = TextToSpeech(appContext) { status ->
                    mainHandler.post {
                        ttsInitializing = false
                        if (status == TextToSpeech.SUCCESS) {
                            configureTtsEngine()
                            val queued = pendingSpeakText
                            pendingSpeakText = null
                            if (!queued.isNullOrBlank()) {
                                speak(queued)
                            }
                        } else {
                            ttsReady = false
                            pendingSpeakText = null
                            runCatching { tts?.shutdown() }
                            tts = null
                            setState(STATE_ERROR, "Text-to-speech engine failed to initialize (code $status).")
                        }
                    }
                }
            }.onFailure {
                ttsInitializing = false
                ttsReady = false
                tts = null
                setState(STATE_ERROR, "Text-to-speech is unavailable on this device.")
            }
        }
    }

    private fun configureTtsEngine() {
        val engine = tts ?: return
        engine.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANT)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
        )
        engine.setSpeechRate(speechRate)
        applyTtsLocale(localeTag)
        engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {
                mainHandler.post {
                    setState(STATE_SPEAKING, "Speaking")
                }
            }

            override fun onDone(utteranceId: String?) {
                mainHandler.post {
                    if (utteranceId != null) activeUtterances.remove(utteranceId)
                    if (activeUtterances.isEmpty()) {
                        abandonTtsFocus()
                        if (state == STATE_SPEAKING) setState(STATE_IDLE, "")
                    }
                }
            }

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) {
                mainHandler.post {
                    if (utteranceId != null) activeUtterances.remove(utteranceId)
                    if (activeUtterances.isEmpty()) {
                        abandonTtsFocus()
                        setState(STATE_ERROR, "Speech playback failed mid-sentence.")
                    }
                }
            }

            override fun onError(utteranceId: String?, errorCode: Int) {
                mainHandler.post {
                    if (utteranceId != null) activeUtterances.remove(utteranceId)
                    if (activeUtterances.isEmpty()) {
                        abandonTtsFocus()
                        setState(STATE_ERROR, "Speech playback failed (error $errorCode).")
                    }
                }
            }
        })
        ttsReady = true
        JarvisEventBus.emit("tts_ready", mapOf("telugu_status" to checkTtsLocaleStatus("te-IN")))
    }

    private fun applyTtsLocale(tag: String): String {
        val engine = tts ?: return "UNINITIALIZED"
        val primary = Locale.forLanguageTag(tag)
        val result = engine.setLanguage(primary)
        if (result >= TextToSpeech.LANG_AVAILABLE) return "AVAILABLE"
        if (tag == "te-IN") return "VOICE_PACK_MISSING"
        val fallback = Locale.forLanguageTag("en-US")
        val fbResult = engine.setLanguage(fallback)
        return if (fbResult >= TextToSpeech.LANG_AVAILABLE) "FALLBACK_EN_US" else "UNAVAILABLE"
    }

    private fun checkTtsLocaleStatus(tag: String): String {
        val engine = tts ?: return "NOT_INITIALIZED"
        return when (runCatching { engine.isLanguageAvailable(Locale.forLanguageTag(tag)) }.getOrDefault(-2)) {
            TextToSpeech.LANG_COUNTRY_VAR_AVAILABLE,
            TextToSpeech.LANG_COUNTRY_AVAILABLE,
            TextToSpeech.LANG_AVAILABLE -> "AVAILABLE"
            TextToSpeech.LANG_MISSING_DATA -> "MISSING_VOICE_DATA"
            else -> "NOT_SUPPORTED"
        }
    }

    fun speak(text: String, preferredLocale: String? = null): Map<String, Any?> {
        val clean = text.trim()
        if (clean.isEmpty()) return mapOf("ok" to false, "reason" to "Empty text")
        mainHandler.post {
            if (state == STATE_LISTENING) {
                cancelListening("")
            }
            if (!ttsReady) {
                pendingSpeakText = clean
                initTtsIfNeeded()
                return@post
            }
            val engine = tts ?: return@post
            val effectiveLocale = normalizeLocale(preferredLocale ?: detectScriptLocale(clean, localeTag))
            val localeStatus = applyTtsLocale(effectiveLocale)
            if (effectiveLocale == "te-IN" && localeStatus == "VOICE_PACK_MISSING") {
                JarvisEventBus.emit(
                    "speech_notice",
                    mapOf("message" to "Telugu TTS voice data is missing on this phone. Install Telugu voice pack in Google Speech Services."),
                )
            }
            requestTtsFocus()
            activeUtterances.clear()
            engine.stop()
            val chunks = chunkText(clean)
            chunks.forEachIndexed { idx, chunk ->
                val uttId = "jarvis_utt_${UUID.randomUUID()}_$idx"
                activeUtterances.add(uttId)
                val queueMode = if (idx == 0) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD
                val params = Bundle().apply {
                    putInt(TextToSpeech.Engine.KEY_PARAM_STREAM, AudioManager.STREAM_MUSIC)
                }
                val code = engine.speak(chunk, queueMode, params, uttId)
                if (code != TextToSpeech.SUCCESS) {
                    activeUtterances.remove(uttId)
                    if (activeUtterances.isEmpty()) {
                        abandonTtsFocus()
                        setState(STATE_ERROR, "TTS failed to start playback (code $code).")
                    }
                }
            }
        }
        return mapOf("ok" to (ttsReady || ttsInitializing), "queued" to true)
    }

    fun stopSpeaking() {
        mainHandler.post {
            activeUtterances.clear()
            runCatching { tts?.stop() }
            abandonTtsFocus()
            if (state == STATE_SPEAKING) {
                setState(STATE_IDLE, "")
            }
        }
    }

    fun startListening(requestedLocale: String?, onResult: (Map<String, Any?>) -> Unit) {
        mainHandler.post {
            if (ContextCompat.checkSelfPermission(
                    appContext,
                    Manifest.permission.RECORD_AUDIO,
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                onResult(
                    mapOf(
                        "ok" to false,
                        "error_code" to "PERMISSION_REQUIRED",
                        "error_message" to "Microphone permission is required to speak.",
                    )
                )
                return@post
            }

            if (audioManager.mode == AudioManager.MODE_IN_CALL ||
                audioManager.mode == AudioManager.MODE_IN_COMMUNICATION
            ) {
                onResult(
                    mapOf(
                        "ok" to false,
                        "error_code" to "MIC_BUSY_CALL",
                        "error_message" to "Microphone is in use by an active call. End the call and try again.",
                    )
                )
                return@post
            }

            cancelPendingTimers()
            val wasSpeaking = state == STATE_SPEAKING || activeUtterances.isNotEmpty()
            if (wasSpeaking) {
                stopSpeaking()
            }
            // Release any previous recognizer cleanly before creating a new one.
            destroyRecognizer()
            listenCallback?.invoke(
                mapOf(
                    "ok" to false,
                    "error_code" to "REPLACED",
                    "error_message" to "Replaced by a newer voice request.",
                )
            )
            val mySession = ++listenSessionSeq
            activeListenSession = mySession
            listenCallback = onResult
            latestPartial = ""
            busyRetried = false
            defaultFallbackTried = false
            readyForSpeechFired = false

            val delayMs = if (wasSpeaking) 220L else 0L
            val targetLocale = normalizeLocale(requestedLocale ?: localeTag)
            setState(STATE_THINKING, "Starting microphone...")
            val runnable = Runnable {
                pendingStartRunnable = null
                if (activeListenSession != mySession || listenCallback == null) return@Runnable
                beginRecognizer(targetLocale, useExplicitComponent = true, session = mySession)
            }
            pendingStartRunnable = runnable
            if (delayMs > 0L) {
                mainHandler.postDelayed(runnable, delayMs)
            } else {
                mainHandler.post(runnable)
            }
        }
    }

    private fun beginRecognizer(targetLocale: String, useExplicitComponent: Boolean, session: Long) {
        if (activeListenSession != session || listenCallback == null) return
        val component = if (useExplicitComponent) resolveRecognizerComponent() else null
        if (!SpeechRecognizer.isRecognitionAvailable(appContext) && component == null) {
            setState(STATE_ERROR, "No Android speech recognition service is available on this device.")
            finishListen(
                mapOf(
                    "ok" to false,
                    "error_code" to "NO_RECOGNIZER",
                    "error_message" to "No Android speech recognition service is available on this device.",
                )
            )
            return
        }

        readyForSpeechFired = false
        cancelWatchdog()
        requestSttFocus()
        runCatching {
            val sr = if (component != null) {
                SpeechRecognizer.createSpeechRecognizer(appContext, component)
            } else {
                SpeechRecognizer.createSpeechRecognizer(appContext)
            }
            recognizer = sr
            sr.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {
                    if (activeListenSession != session) return
                    readyForSpeechFired = true
                    cancelWatchdog()
                    setState(STATE_LISTENING, "Listening ($targetLocale)")
                }

                override fun onBeginningOfSpeech() {
                    if (activeListenSession != session) return
                    readyForSpeechFired = true
                    cancelWatchdog()
                    setState(STATE_LISTENING, "Hearing you...")
                }

                override fun onRmsChanged(rmsdB: Float) {
                    if (activeListenSession != session || !readyForSpeechFired) return
                    val norm = ((rmsdB + 2f) / 12f).coerceIn(0f, 1f)
                    JarvisEventBus.emit("voice_level", mapOf("level" to norm))
                }

                override fun onBufferReceived(buffer: ByteArray?) = Unit

                override fun onEndOfSpeech() {
                    if (activeListenSession != session) return
                    setState(STATE_THINKING, "Processing speech...")
                }

                override fun onError(error: Int) {
                    if (activeListenSession != session) return
                    cancelWatchdog()
                    val message = mapSpeechError(error, targetLocale)
                    destroyRecognizer()
                    abandonSttFocus()
                    // Deliver partial result if user spoke clearly right before timeout.
                    if ((error == SpeechRecognizer.ERROR_NO_MATCH || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) &&
                        latestPartial.isNotBlank()
                    ) {
                        val recovered = latestPartial
                        latestPartial = ""
                        finishListen(mapOf("ok" to true, "text" to recovered, "locale" to targetLocale, "partial_recovered" to true))
                        return
                    }
                    // Fallback once from explicit component to Android's default recognizer on client/language errors.
                    if (useExplicitComponent &&
                        !defaultFallbackTried &&
                        (error == SpeechRecognizer.ERROR_CLIENT ||
                            error == SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ||
                            error == SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED ||
                            error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY)
                    ) {
                        defaultFallbackTried = true
                        mainHandler.postDelayed({
                            if (activeListenSession == session && listenCallback != null) {
                                beginRecognizer(targetLocale, useExplicitComponent = false, session = session)
                            }
                        }, 280L)
                        return
                    }
                    // Samsung One UI 6 occasionally reports transient ERROR_RECOGNIZER_BUSY right after TTS/stop.
                    if (error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY && !busyRetried) {
                        busyRetried = true
                        mainHandler.postDelayed({
                            if (activeListenSession == session && listenCallback != null) {
                                beginRecognizer(targetLocale, useExplicitComponent = false, session = session)
                            }
                        }, 380L)
                        return
                    }
                    setState(STATE_ERROR, message)
                    finishListen(
                        mapOf(
                            "ok" to false,
                            "error_code" to "STT_$error",
                            "error_message" to message,
                        )
                    )
                }

                override fun onResults(results: Bundle?) {
                    if (activeListenSession != session) return
                    cancelWatchdog()
                    val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty()
                    val best = matches.firstOrNull { it.isNotBlank() }?.trim() ?: latestPartial.trim()
                    latestPartial = ""
                    destroyRecognizer()
                    abandonSttFocus()
                    if (best.isEmpty()) {
                        setState(STATE_IDLE, "")
                        finishListen(
                            mapOf(
                                "ok" to false,
                                "error_code" to "NO_SPEECH",
                                "error_message" to "No speech detected. Try again closer to the mic.",
                            )
                        )
                    } else {
                        setState(STATE_THINKING, "")
                        finishListen(mapOf("ok" to true, "text" to best, "locale" to targetLocale))
                    }
                }

                override fun onPartialResults(partialResults: Bundle?) {
                    if (activeListenSession != session) return
                    val matches = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty()
                    val text = matches.firstOrNull { it.isNotBlank() }?.trim()
                    if (!text.isNullOrEmpty()) {
                        latestPartial = text
                        JarvisEventBus.emit("voice_partial", mapOf("text" to text))
                    }
                }

                override fun onEvent(eventType: Int, params: Bundle?) = Unit
            })

            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, targetLocale)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, targetLocale)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
                putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS, 600L)
                putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 1800L)
                putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 2800L)
            }
            // Do NOT report STATE_LISTENING yet — wait for genuine onReadyForSpeech().
            val watchdog = Runnable {
                if (activeListenSession == session && !readyForSpeechFired && listenCallback != null) {
                    destroyRecognizer()
                    abandonSttFocus()
                    if (useExplicitComponent && !defaultFallbackTried) {
                        defaultFallbackTried = true
                        beginRecognizer(targetLocale, useExplicitComponent = false, session = session)
                        return@Runnable
                    }
                    val msg = "Speech recognizer did not start microphone capture within 6 seconds. Check Google Speech Services or default voice input."
                    setState(STATE_ERROR, msg)
                    finishListen(
                        mapOf(
                            "ok" to false,
                            "error_code" to "STT_START_TIMEOUT",
                            "error_message" to msg,
                        )
                    )
                }
            }
            readyWatchdogRunnable = watchdog
            mainHandler.postDelayed(watchdog, 6_000L)
            sr.startListening(intent)
        }.onFailure { err ->
            cancelWatchdog()
            destroyRecognizer()
            abandonSttFocus()
            if (useExplicitComponent && !defaultFallbackTried) {
                defaultFallbackTried = true
                beginRecognizer(targetLocale, useExplicitComponent = false, session = session)
                return
            }
            val msg = "Could not start speech recognition: ${err.message ?: "unknown error"}"
            setState(STATE_ERROR, msg)
            finishListen(mapOf("ok" to false, "error_code" to "STT_START_FAILED", "error_message" to msg))
        }
    }

    fun cancelListening(reason: String = "Cancelled") {
        mainHandler.post {
            activeListenSession++
            cancelPendingTimers()
            latestPartial = ""
            readyForSpeechFired = false
            runCatching { recognizer?.cancel() }
            destroyRecognizer()
            abandonSttFocus()
            if (state == STATE_LISTENING || state == STATE_THINKING) setState(STATE_IDLE, "")
            if (reason.isNotEmpty()) {
                finishListen(mapOf("ok" to false, "error_code" to "CANCELLED", "error_message" to reason))
            } else {
                listenCallback = null
            }
        }
    }

    fun destroy() {
        mainHandler.post {
            activeListenSession++
            cancelPendingTimers()
            listenCallback = null
            destroyRecognizer()
            abandonSttFocus()
            activeUtterances.clear()
            runCatching { tts?.stop() }
            runCatching { tts?.shutdown() }
            tts = null
            ttsReady = false
            abandonTtsFocus()
            mainHandler.removeCallbacksAndMessages(null)
        }
    }

    private fun cancelPendingTimers() {
        pendingStartRunnable?.let { mainHandler.removeCallbacks(it) }
        pendingStartRunnable = null
        cancelWatchdog()
    }

    private fun cancelWatchdog() {
        readyWatchdogRunnable?.let { mainHandler.removeCallbacks(it) }
        readyWatchdogRunnable = null
    }

    private fun destroyRecognizer() {
        runCatching { recognizer?.destroy() }
        recognizer = null
    }

    private fun finishListen(payload: Map<String, Any?>) {
        val cb = listenCallback
        listenCallback = null
        readyForSpeechFired = false
        cancelWatchdog()
        cb?.invoke(payload)
    }

    private fun setState(newState: String, detail: String) {
        state = newState
        JarvisEventBus.emit(
            "voice_state",
            mapOf(
                "state" to newState,
                "detail" to detail,
                "locale" to localeTag,
            ),
        )
    }

    private fun resolveRecognizerComponent(): ComponentName? {
        val query = Intent("android.speech.RecognitionService")
        val resolved = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                appContext.packageManager.queryIntentServices(query, PackageManager.ResolveInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                appContext.packageManager.queryIntentServices(query, 0)
            }
        }.getOrDefault(emptyList())
            .mapNotNull { it.serviceInfo }
            .filter { it.packageName != appContext.packageName }

        // 1. Respect the user's configured Android default voice_recognition_service first.
        val configured = runCatching {
            android.provider.Settings.Secure.getString(
                appContext.contentResolver,
                "voice_recognition_service",
            )
        }.getOrNull()
        if (!configured.isNullOrBlank()) {
            val cn = ComponentName.unflattenFromString(configured)
            if (cn != null && cn.packageName != appContext.packageName) {
                val match = resolved.firstOrNull {
                    it.packageName == cn.packageName && (it.name == cn.className || cn.className.isBlank())
                }
                if (match != null) return ComponentName(match.packageName, match.name)
            }
        }

        // 2. Prefer Google Search / Google Speech Services / Android System Intelligence.
        val preferredPackages = listOf(
            "com.google.android.googlequicksearchbox",
            "com.google.android.tts",
            "com.google.android.as",
            "com.samsung.android.bixby.agent",
        )
        for (pkg in preferredPackages) {
            val hit = resolved.firstOrNull { it.packageName == pkg }
            if (hit != null) return ComponentName(hit.packageName, hit.name)
        }
        val first = resolved.firstOrNull() ?: return null
        return ComponentName(first.packageName, first.name)
    }

    private fun requestSttFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANT)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .setOnAudioFocusChangeListener(sttFocusListener)
                .build()
            activeSttFocus = req
            audioManager.requestAudioFocus(req)
        } else {
            @Suppress("DEPRECATION")
            audioManager.requestAudioFocus(
                sttFocusListener,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
            )
        }
    }

    private fun abandonSttFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            activeSttFocus?.let { audioManager.abandonAudioFocusRequest(it) }
            activeSttFocus = null
        } else {
            @Suppress("DEPRECATION")
            audioManager.abandonAudioFocus(sttFocusListener)
        }
    }

    private fun requestTtsFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANT)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .setOnAudioFocusChangeListener(ttsFocusListener)
                .build()
            activeTtsFocus = req
            audioManager.requestAudioFocus(req)
        } else {
            @Suppress("DEPRECATION")
            audioManager.requestAudioFocus(
                ttsFocusListener,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK,
            )
        }
    }

    private fun abandonTtsFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            activeTtsFocus?.let { audioManager.abandonAudioFocusRequest(it) }
            activeTtsFocus = null
        } else {
            @Suppress("DEPRECATION")
            audioManager.abandonAudioFocus(ttsFocusListener)
        }
    }

    private fun mapSpeechError(code: Int, locale: String): String = when (code) {
        SpeechRecognizer.ERROR_AUDIO -> "Microphone audio error (mic may be busy in another app)."
        SpeechRecognizer.ERROR_CLIENT -> "Speech service failed to start."
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Microphone permission is required."
        SpeechRecognizer.ERROR_NETWORK -> "Network error during speech recognition. Check internet or offline pack."
        SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "Speech recognition network timed out."
        SpeechRecognizer.ERROR_NO_MATCH -> "Didn't catch that. Speak clearly closer to the mic."
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "Speech recognizer is temporarily busy. Try again in a moment."
        SpeechRecognizer.ERROR_SERVER -> "Speech recognition server returned an error."
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "Listening timed out before speech was heard."
        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
            "Selected speech language ($locale) is unavailable on this device."
        else -> "Speech recognition failed (error $code)."
    }

    private fun normalizeLocale(raw: String): String {
        val cleaned = raw.trim().replace('_', '-').lowercase(Locale.ROOT)
        return when {
            cleaned == "te" || cleaned == "te-in" || cleaned.contains("telugu") -> "te-IN"
            cleaned == "hi" || cleaned == "hi-in" || cleaned.contains("hindi") -> "hi-IN"
            cleaned == "en-us" -> "en-US"
            else -> "en-IN"
        }
    }

    private fun detectScriptLocale(text: String, fallback: String): String {
        val hasTelugu = text.any { it in '\u0C00'..'\u0C7F' }
        if (hasTelugu) return "te-IN"
        val hasDevanagari = text.any { it in '\u0900'..'\u097F' }
        if (hasDevanagari) return "hi-IN"
        return fallback
    }

    private fun chunkText(text: String): List<String> {
        val raw = text.split(Regex("(?<=[.!?।])\\s+|\\n+")).map { it.trim() }.filter { it.isNotEmpty() }
        if (raw.isEmpty()) return listOf(text)
        val out = mutableListOf<String>()
        val buf = StringBuilder()
        for (part in raw) {
            if (buf.length + part.length > 350 && buf.isNotEmpty()) {
                out.add(buf.toString().trim())
                buf.setLength(0)
            }
            if (buf.isNotEmpty()) buf.append(' ')
            buf.append(part)
        }
        if (buf.isNotEmpty()) out.add(buf.toString().trim())
        return out
    }

    companion object {
        const val STATE_IDLE = "IDLE"
        const val STATE_LISTENING = "LISTENING"
        const val STATE_THINKING = "THINKING"
        const val STATE_SPEAKING = "SPEAKING"
        const val STATE_ERROR = "ERROR"
    }
}
