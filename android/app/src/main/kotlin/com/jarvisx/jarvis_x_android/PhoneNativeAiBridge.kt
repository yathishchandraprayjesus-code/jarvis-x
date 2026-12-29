package com.jarvisx.jarvis_x_android

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import java.util.Locale

/**
 * Phone-native AI-to-AI interaction & automation engine.
 *
 * Uses official Android launch intents + AccessibilityService UI interaction:
 * 1. Discovers installed AI & creative applications and persists into app_capabilities.
 * 2. Launches the actual requested app.
 * 3. Detects login walls, CAPTCHAs, and sensitive windows (never bypasses).
 * 4. Enters the prompt through the app's normal editable field.
 * 5. Submits through the app's normal send/generate control.
 * 6. Polls visible screen text until the actual response stabilizes.
 * 7. Returns ONLY observed screen text — never fabricates AI responses.
 */
class PhoneNativeAiBridge(
    private val context: Context,
    private val db: JarvisDatabase,
    private val apps: CreativeAndAppBridge,
) {
    private val appContext = context.applicationContext

    data class AiAppSpec(
        val key: String,
        val displayName: String,
        val knownPackages: List<String>,
        val webFallbackUrl: String? = null,
        val promptHints: List<String> = listOf("Ask", "Message", "Prompt", "Describe", "Type", "Search"),
        val submitHints: List<String> = listOf("Send", "Submit", "Generate", "Create", "Ask", "Arrow upward", "Post"),
    )

    private val catalog = listOf(
        AiAppSpec("muse", "Muse", emptyList(), "https://muse.ai"),
        AiAppSpec("chatgpt", "ChatGPT", listOf("com.openai.chatgpt"), "https://chatgpt.com"),
        AiAppSpec("claude", "Claude", listOf("com.anthropic.claude"), "https://claude.ai"),
        AiAppSpec("perplexity", "Perplexity", listOf("ai.perplexity.app.android"), "https://www.perplexity.ai"),
        AiAppSpec("copilot", "Copilot", listOf("com.microsoft.copilot")),
        AiAppSpec("gemini_app", "Gemini", listOf("com.google.android.apps.bard")),
        AiAppSpec("canva", "Canva", listOf("com.canva.editor")),
        AiAppSpec("capcut", "CapCut", listOf("com.lemon.lvoverseas")),
        AiAppSpec("adobe_express", "Adobe Express", listOf("com.adobe.spark.post")),
        AiAppSpec("google_flow", "Google Flow", listOf("com.android.chrome"), CreativeAndAppBridge.DEFAULT_GOOGLE_FLOW_URL),
    )

    fun discoverAndPersistAiApps(): List<Map<String, Any?>> {
        val launcher = listLauncherEntries()
        val results = mutableListOf<Map<String, Any?>>()

        for (spec in catalog) {
            val matchedPkg = when (spec.key) {
                "muse" -> launcher.firstOrNull { (label, pkg) ->
                    val l = label.lowercase(Locale.ROOT)
                    val p = pkg.lowercase(Locale.ROOT)
                    (l == "muse" || l.contains("meta muse") || p.contains("muse.ai") || p.contains(".muse")) &&
                        pkg != appContext.packageName
                }?.second
                "google_flow" -> if (apps.isPackageInstalled("com.android.chrome")) "com.android.chrome" else null
                else -> spec.knownPackages.firstOrNull { apps.isPackageInstalled(it) }
                    ?: launcher.firstOrNull { (label, pkg) ->
                        label.lowercase(Locale.ROOT).contains(spec.displayName.lowercase(Locale.ROOT)) &&
                            pkg != appContext.packageName
                    }?.second
            }

            val status = when {
                matchedPkg != null && spec.key == "google_flow" -> "WEB_VIA_CHROME"
                matchedPkg != null -> "INSTALLED"
                spec.webFallbackUrl != null -> "WEB_FALLBACK_ONLY"
                else -> "NOT_INSTALLED"
            }

            db.upsertAppCapability(
                appKey = spec.key,
                displayName = spec.displayName,
                packageName = matchedPkg.orEmpty(),
                status = status,
            )

            results.add(
                mapOf(
                    "app_key" to spec.key,
                    "display_name" to spec.displayName,
                    "package_name" to matchedPkg.orEmpty(),
                    "status" to status,
                    "installed" to (matchedPkg != null && spec.key != "google_flow"),
                    "web_url" to spec.webFallbackUrl,
                )
            )
        }
        return results
    }

    @Volatile
    private var cancelGeneration: Long = 0L

    fun cancelActiveSession() {
        cancelGeneration++
    }

    /**
     * Executes real phone-native prompt submission and response capture inside
     * an installed AI app using AccessibilityService. Never fabricates output.
     */
    fun sendPromptAndCaptureResponse(
        appKey: String,
        prompt: String,
        waitTimeoutMs: Long = 28_000L,
        allowWebFallback: Boolean = true,
    ): Map<String, Any?> {
        val myGen = ++cancelGeneration
        val cleanPrompt = prompt.trim()
        if (cleanPrompt.isEmpty()) {
            return mapOf("ok" to false, "status" to "EMPTY_PROMPT", "reason" to "Instruction text is empty.")
        }

        val discovered = discoverAndPersistAiApps()
        val keyNorm = appKey.trim().lowercase(Locale.ROOT)
        val entry = discovered.firstOrNull {
            it["app_key"] == keyNorm ||
                it["display_name"].toString().lowercase(Locale.ROOT).contains(keyNorm)
        }
        val spec = catalog.firstOrNull { it.key == entry?.get("app_key") }
            ?: return mapOf(
                "ok" to false,
                "status" to "UNSUPPORTED_APP",
                "reason" to "App '$appKey' is not in the supported AI app list.",
            )

        stageClipboard("JARVIS X -> ${spec.displayName}", cleanPrompt)

        val pkg = entry?.get("package_name")?.toString().orEmpty()
        if (pkg.isEmpty() && !allowWebFallback) {
            return mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "app_key" to spec.key,
                "reason" to "${spec.displayName} native app is not installed on this phone — skipped background browser hijack.",
            )
        }
        val launched: Boolean
        val targetPackage: String
        if (spec.key == "google_flow" && spec.webFallbackUrl != null) {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(spec.webFallbackUrl)).apply {
                if (apps.isPackageInstalled("com.android.chrome")) setPackage("com.android.chrome")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            targetPackage = "com.android.chrome"
            launched = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        } else if (pkg.isNotEmpty()) {
            val launch = appContext.packageManager.getLaunchIntentForPackage(pkg)
                ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            targetPackage = pkg
            launched = launch != null && runCatching { appContext.startActivity(launch); true }.getOrDefault(false)
        } else if (spec.webFallbackUrl != null) {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(spec.webFallbackUrl)).apply {
                if (apps.isPackageInstalled("com.android.chrome")) setPackage("com.android.chrome")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            targetPackage = "com.android.chrome"
            launched = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        } else {
            return mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "app_key" to spec.key,
                "reason" to "${spec.displayName} is not installed on this phone.",
            )
        }

        if (!launched) {
            return mapOf(
                "ok" to false,
                "status" to "LAUNCH_FAILED",
                "app_key" to spec.key,
                "reason" to "Could not open ${spec.displayName}. Your instruction is copied to clipboard.",
            )
        }

        if (!JarvisAccessibilityService.isBound()) {
            return mapOf(
                "ok" to false,
                "status" to "ACCESSIBILITY_NOT_BOUND",
                "app_key" to spec.key,
                "reason" to "Opened ${spec.displayName} with prompt copied to clipboard, but Device Control (Accessibility) is not active so JARVIS X cannot enter or read the response automatically.",
            )
        }
        if (JarvisAccessibilityService.automationPaused) {
            return mapOf(
                "ok" to false,
                "status" to "AUTOMATION_PAUSED",
                "app_key" to spec.key,
                "reason" to "Visual automation is paused; opened ${spec.displayName} with prompt copied to clipboard.",
            )
        }

        // Wait up to 6s for target app window to settle.
        var activeInspection: Map<String, Any?> = emptyMap()
        val startWait = System.currentTimeMillis()
        while (System.currentTimeMillis() - startWait < 6_000L) {
            if (myGen != cancelGeneration) return cancelledResult(spec)
            Thread.sleep(550)
            activeInspection = JarvisAccessibilityService.inspectScreen()
            if (activeInspection["blocked_sensitive"] == true) {
                return mapOf(
                    "ok" to false,
                    "status" to "BLOCKED_SENSITIVE",
                    "app_key" to spec.key,
                    "reason" to "${spec.displayName} opened on a protected login/payment/permission screen. Complete that step manually first.",
                )
            }
            val activePkg = activeInspection["active_package"]?.toString().orEmpty()
            if (activeInspection["ok"] == true && (activePkg == targetPackage || activePkg.contains(spec.key))) {
                break
            }
        }

        val initialTexts = extractVisibleTextSet(activeInspection)
        if (looksLikeAuthOrBotCheck(initialTexts)) {
            return mapOf(
                "ok" to false,
                "status" to "AUTH_OR_CHECK_REQUIRED",
                "app_key" to spec.key,
                "reason" to "${spec.displayName} is showing a sign-in or verification check. Sign in directly on your phone — JARVIS X will not bypass authentication or CAPTCHAs.",
            )
        }

        if (myGen != cancelGeneration) return cancelledResult(spec)

        // Enter instruction into editable prompt field (prefer hint matches, else first editable).
        var typed: Map<String, Any?> = mapOf("ok" to false)
        for (hint in spec.promptHints) {
            val attempt = JarvisAccessibilityService.typeText(hint, cleanPrompt)
            if (attempt["ok"] == true) {
                typed = attempt
                break
            }
        }
        if (typed["ok"] != true) {
            typed = JarvisAccessibilityService.typeText("", cleanPrompt)
        }
        if (typed["ok"] != true) {
            return mapOf(
                "ok" to false,
                "status" to "INPUT_FIELD_NOT_FOUND",
                "app_key" to spec.key,
                "reason" to "Opened ${spec.displayName}, but no accessible prompt input box was found. Prompt is copied to clipboard.",
            )
        }

        val baselineAfterType = extractVisibleTextSet(JarvisAccessibilityService.inspectScreen())

        // Submit instruction through normal UI button (EditText nodes excluded in AccessibilityService).
        var submitted = false
        for (btn in spec.submitHints) {
            if (myGen != cancelGeneration) return cancelledResult(spec)
            val click = JarvisAccessibilityService.clickText(btn)
            if (click["ok"] == true && click["ui_changed"] == true) {
                submitted = true
                break
            }
        }
        // API 30+ keyboard Enter fallback for apps with unlabeled icon-only send buttons.
        if (!submitted) {
            val imeRes = JarvisAccessibilityService.performImeEnter()
            submitted = imeRes["verified"] == true
        }
        if (!submitted) {
            return mapOf(
                "ok" to false,
                "status" to "SUBMIT_CONTROL_NOT_FOUND",
                "app_key" to spec.key,
                "reason" to "Entered prompt in ${spec.displayName}, but could not verify tapping the Send/Submit button. Tap Send once in ${spec.displayName}.",
            )
        }

        // Poll for real response text until it stabilizes across 2 consecutive polls.
        val promptPrefix = cleanPrompt.take(40).lowercase(Locale.ROOT)
        val deadline = System.currentTimeMillis() + waitTimeoutMs.coerceIn(8_000L, 45_000L)
        var lastSnapshot = ""
        var stablePolls = 0
        var latestCaptured = ""
        while (System.currentTimeMillis() < deadline) {
            if (myGen != cancelGeneration) return cancelledResult(spec)
            Thread.sleep(1_300)
            val snap = JarvisAccessibilityService.inspectScreen()
            if (snap["ok"] != true) continue
            val currentPkg = snap["active_package"]?.toString().orEmpty()
            // Abort cleanly if user switched away so unrelated screen text is never captured as AI output.
            if (currentPkg.isNotEmpty() && currentPkg != targetPackage && !currentPkg.contains(spec.key)) {
                return mapOf(
                    "ok" to false,
                    "status" to "TARGET_APP_BACKGROUNDED",
                    "app_key" to spec.key,
                    "display_name" to spec.displayName,
                    "reason" to "Stopped waiting because you navigated away from ${spec.displayName}.",
                )
            }
            val texts = extractVisibleTextSet(snap)
            if (looksLikeAuthOrBotCheck(texts)) {
                return mapOf(
                    "ok" to false,
                    "status" to "AUTH_OR_CHECK_REQUIRED",
                    "app_key" to spec.key,
                    "reason" to "${spec.displayName} requested authentication or verification after submitting.",
                )
            }
            val newLines = texts.filter { t ->
                val low = t.lowercase(Locale.ROOT)
                t !in baselineAfterType &&
                    t != cleanPrompt &&
                    (promptPrefix.length < 16 || !low.startsWith(promptPrefix)) &&
                    t.length >= 4 &&
                    !NOISE_LABELS.contains(low) &&
                    !low.endsWith("thinking...") &&
                    !low.endsWith("searching...")
            }
            val joined = newLines.joinToString("\n").take(3500)
            if (joined.isNotBlank()) {
                latestCaptured = joined
                if (joined == lastSnapshot) {
                    stablePolls++
                    if (stablePolls >= 2) break
                } else {
                    lastSnapshot = joined
                    stablePolls = 0
                }
            }
        }

        return if (latestCaptured.isNotBlank()) {
            val words = latestCaptured.split(Regex("\\s+")).count { it.isNotBlank() }
            val lowerOut = latestCaptured.lowercase(Locale.ROOT)
            val containsError = lowerOut.contains("something went wrong") ||
                lowerOut.contains("rate limit") ||
                lowerOut.contains("unable to process")
            val quality = when {
                containsError -> "error_or_blocked"
                words >= 15 -> "substantive"
                else -> "brief"
            }
            mapOf(
                "ok" to !containsError,
                "status" to if (containsError) "APP_REPORTED_ERROR" else "RESPONSE_CAPTURED",
                "app_key" to spec.key,
                "display_name" to spec.displayName,
                "captured_response" to latestCaptured,
                "word_count" to words,
                "response_quality" to quality,
                "contains_error" to containsError,
                "reason" to if (containsError) {
                    "${spec.displayName} returned an error message on screen."
                } else {
                    "Captured real response from ${spec.displayName} ($words words, $quality)."
                },
            )
        } else {
            mapOf(
                "ok" to false,
                "status" to "TIMEOUT_NO_RESPONSE",
                "app_key" to spec.key,
                "display_name" to spec.displayName,
                "reason" to "Submitted prompt in ${spec.displayName}, but no readable response text appeared before timeout.",
            )
        }
    }

    private fun cancelledResult(spec: AiAppSpec): Map<String, Any?> = mapOf(
        "ok" to false,
        "status" to "CANCELLED",
        "app_key" to spec.key,
        "display_name" to spec.displayName,
        "reason" to "Cancelled ${spec.displayName} interaction.",
    )

    private fun extractVisibleTextSet(inspection: Map<String, Any?>): List<String> {
        @Suppress("UNCHECKED_CAST")
        val elements = inspection["elements"] as? List<Map<String, Any?>> ?: return emptyList()
        val seen = LinkedHashSet<String>()
        for (el in elements) {
            val txt = (el["text"] as? String)?.trim().orEmpty()
            val desc = (el["content_desc"] as? String)?.trim().orEmpty()
            if (txt.isNotEmpty()) seen.add(txt)
            else if (desc.isNotEmpty()) seen.add(desc)
        }
        return seen.toList()
    }

    private fun looksLikeAuthOrBotCheck(texts: List<String>): Boolean {
        val joined = texts.joinToString(" ").lowercase(Locale.ROOT)
        return AUTH_MARKERS.any { joined.contains(it) }
    }

    private fun listLauncherEntries(): List<Pair<String, String>> {
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val infos = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                appContext.packageManager.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                appContext.packageManager.queryIntentActivities(intent, 0)
            }
        }.getOrDefault(emptyList())
        return infos.mapNotNull { ri ->
            val ai = ri.activityInfo ?: return@mapNotNull null
            val label = runCatching { ri.loadLabel(appContext.packageManager).toString() }.getOrDefault("")
            label to ai.packageName
        }
    }

    private fun stageClipboard(label: String, text: String) {
        val cm = appContext.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
        cm.setPrimaryClip(ClipData.newPlainText(label, text))
    }

    companion object {
        private val AUTH_MARKERS = listOf(
            "sign in to continue",
            "log in to continue",
            "verify you are human",
            "captcha",
            "enter verification code",
            "choose an account",
            "two-factor",
            "confirm your identity",
        )
        private val NOISE_LABELS = setOf(
            "send", "stop", "copy", "share", "new chat", "thinking...", "generating...", "regenerate", "like", "dislike",
        )
    }
}
