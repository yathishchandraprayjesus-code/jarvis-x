package com.jarvisx.jarvis_x_android

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.ContactsContract
import android.provider.MediaStore
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.Locale

/**
 * Handles real device app discovery (including dynamic Muse detection),
 * Unicode English/Telugu contact lookup, verified WhatsApp execution,
 * web/media launch intents, real storefront product extraction (JSON-LD
 * @graph + relative image URLs), and strict Canva / Google Flow / CapCut
 * workflows using actual product images.
 *
 * Never invents fake APIs, scrapes protected services, or silently
 * substitutes an internal generator for explicitly requested external tools.
 */
class CreativeAndAppBridge(private val context: Context) {

    private val appContext = context.applicationContext

    private val workspaceDir: File
        get() = File(appContext.filesDir, "jarvis_workspace").also { it.mkdirs() }

    private val latestProductMetaFile: File
        get() = File(workspaceDir, "latest_product.json")

    private fun listLauncherApps(): List<Triple<String, String, String>> {
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val resolveInfos = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                appContext.packageManager.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                appContext.packageManager.queryIntentActivities(intent, 0)
            }
        }.getOrDefault(emptyList())
        return resolveInfos.mapNotNull { ri ->
            val ai = ri.activityInfo ?: return@mapNotNull null
            val label = runCatching { ri.loadLabel(appContext.packageManager).toString() }.getOrNull().orEmpty()
            Triple(label, ai.packageName, ai.name)
        }
    }

    fun discoverInstalledApps(): Map<String, Boolean> {
        val installed = mapOf(
            "dialer" to (findInstalledPackage("dialer") != null || canResolveIntent(Intent(Intent.ACTION_DIAL))),
            "contacts" to (findInstalledPackage("contacts") != null),
            "camera" to (findInstalledPackage("camera") != null || canResolveIntent(Intent(MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA))),
            "gallery" to (findInstalledPackage("gallery") != null),
            "whatsapp" to isPackageInstalled("com.whatsapp"),
            "whatsapp_business" to isPackageInstalled("com.whatsapp.w4b"),
            "canva" to (findInstalledPackage("canva") != null),
            "capcut" to (findInstalledPackage("capcut") != null),
            "adobe_express" to (findInstalledPackage("adobe express") != null || isPackageInstalled("com.adobe.spark.post")),
            "gemini_app" to (findInstalledPackage("gemini") != null),
            "chrome" to isPackageInstalled("com.android.chrome"),
            "youtube" to isPackageInstalled("com.google.android.youtube"),
            "youtube_music" to isPackageInstalled("com.google.android.apps.youtube.music"),
            "spotify" to isPackageInstalled("com.spotify.music"),
            "instagram" to isPackageInstalled("com.instagram.android"),
            "facebook" to isPackageInstalled("com.facebook.katana"),
            "messenger" to isPackageInstalled("com.facebook.orca"),
            "tiktok" to isPackageInstalled("com.zhiliaoapp.musically"),
            "pinterest" to isPackageInstalled("com.pinterest"),
            "twitter" to isPackageInstalled("com.twitter.android"),
            "telegram" to isPackageInstalled("org.telegram.messenger"),
            "linkedin" to isPackageInstalled("com.linkedin.android"),
            "maps" to isPackageInstalled("com.google.android.apps.maps"),
            "gmail" to isPackageInstalled("com.google.android.gm"),
            "muse_app" to (findMuseApp() != null),
            "google_tts" to isPackageInstalled("com.google.android.tts"),
            "samsung_tts" to isPackageInstalled("com.samsung.SMT"),
        )
        return installed
    }

    private fun canResolveIntent(intent: Intent): Boolean =
        intent.resolveActivity(appContext.packageManager) != null

    private fun findMuseApp(): Pair<String, String>? {
        val candidates = listLauncherApps().filter { (label, pkg, _) ->
            val l = label.lowercase(Locale.ROOT)
            val p = pkg.lowercase(Locale.ROOT)
            (l == "muse" || l.contains("meta muse") || p.contains("muse.ai") || p.contains(".muse")) &&
                pkg != appContext.packageName
        }
        val best = candidates.firstOrNull() ?: return null
        return best.first to best.second
    }

    /** Reports real Muse app / supported integration availability without inventing an API. */
    fun detectMuse(): Map<String, Any?> {
        val native = findMuseApp()
        val whatsappInstalled = isPackageInstalled("com.whatsapp") || isPackageInstalled("com.whatsapp.w4b")
        return mapOf(
            "ok" to true,
            "native_app_installed" to (native != null),
            "native_app_label" to native?.first,
            "native_app_package" to native?.second,
            "whatsapp_channel_available" to whatsappInstalled,
            "web_url" to "https://muse.ai",
            "api_integration_note" to "Meta Muse has no public client API to drive personal sessions from third-party Android apps; launching native app (if installed) or muse.ai is supported cleanly.",
        )
    }

    fun launchMuseWorkflow(prompt: String?): Map<String, Any?> {
        if (!prompt.isNullOrBlank()) {
            stageClipboard("JARVIS X Muse Prompt", prompt.trim())
        }
        val native = findMuseApp()
        if (native != null) {
            val launch = appContext.packageManager.getLaunchIntentForPackage(native.second)
                ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (launch != null && runCatching { appContext.startActivity(launch); true }.getOrDefault(false)) {
                return mapOf(
                    "ok" to true,
                    "status" to "OPENED_MUSE_APP",
                    "package" to native.second,
                    "reason" to "Opened ${native.first}${if (!prompt.isNullOrBlank()) " with your prompt copied to clipboard" else ""}.",
                )
            }
        }
        val webIntent = Intent(Intent.ACTION_VIEW, Uri.parse("https://muse.ai")).apply {
            if (isPackageInstalled("com.android.chrome")) setPackage("com.android.chrome")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val openedWeb = runCatching { appContext.startActivity(webIntent); true }.getOrDefault(false)
        return if (openedWeb) {
            mapOf(
                "ok" to true,
                "status" to "OPENED_MUSE_WEB",
                "reason" to "No standalone Muse Android app was found. Opened muse.ai in browser${if (!prompt.isNullOrBlank()) " with your prompt on clipboard" else ""}.",
            )
        } else {
            mapOf(
                "ok" to false,
                "status" to "MUSE_UNAVAILABLE",
                "reason" to "No standalone Muse app is installed and no browser could open muse.ai.",
            )
        }
    }

    private fun normalizeAppQuery(raw: String): String {
        return raw.trim()
            .lowercase(Locale.ROOT)
            .replace(Regex("[.,!?\"'`]+"), " ")
            .replace(Regex("\\b(open|launch|start|please|the|app|application)\\b"), " ")
            .replace(Regex("\\s+"), " ")
            .trim()
    }

    private fun isGenericSmsQuery(key: String): Boolean {
        val exactSms = setOf(
            "message", "messages", "sms", "text messages", "samsung messages",
            "google messages", "android messages", "మెసేజ్", "మెసేజెస్",
        )
        if (key in exactSms) return true
        // Never treat another app's messages ("instagram messages", "whatsapp message",
        // "facebook messenger", etc.) as Samsung Messages!
        val specificBrands = listOf(
            "whatsapp", "instagram", "insta", "facebook", "messenger", "telegram",
            "tiktok", "pinterest", "twitter", "linkedin", "gmail", "mail", "canva",
            "capcut", "adobe", "flow", "muse", "chatgpt", "claude", "gemini", "discord", "slack",
        )
        if (specificBrands.any { key.contains(it) }) return false
        return key.contains("sms") || key.contains("మెసేజ్") || Regex("\\bmessages?\\b").containsMatchIn(key)
    }

    private fun findInstalledPackage(query: String): String? {
        val key = normalizeAppQuery(query)
        if (key.isEmpty()) return null

        // Explicit brand & product precedence BEFORE generic SMS/phone/browser fallbacks!
        val known = when {
            key.contains("whatsapp business") || key == "wa business" -> listOf("com.whatsapp.w4b")
            key.contains("whatsapp") || key == "wa" || key.contains("వాట్సాప్") ->
                listOf("com.whatsapp", "com.whatsapp.w4b")
            key.contains("instagram") || Regex("\\b(insta|ig)\\b").containsMatchIn(key) || key.contains("ఇన్‌స్టా") ->
                listOf("com.instagram.android")
            key.contains("messenger") || key.contains("fb messenger") ->
                listOf("com.facebook.orca")
            key.contains("facebook") || key == "fb" ->
                listOf("com.facebook.katana")
            key.contains("telegram") || key == "tg" ->
                listOf("org.telegram.messenger")
            key.contains("tiktok") || key == "tik tok" ->
                listOf("com.zhiliaoapp.musically")
            key.contains("pinterest") ->
                listOf("com.pinterest")
            key == "x" || key.contains("twitter") ->
                listOf("com.twitter.android")
            key.contains("linkedin") ->
                listOf("com.linkedin.android")
            key.contains("canva") || key.contains("కాన్వా") ->
                listOf("com.canva.editor")
            key.contains("capcut") || key.contains("cap cut") || key.contains("క్యాప్") ->
                listOf("com.lemon.lvoverseas")
            key.contains("adobe express") || key.contains("adobe") ->
                listOf("com.adobe.spark.post")
            key.contains("chatgpt") || key.contains("chat gpt") ->
                listOf("com.openai.chatgpt")
            key.contains("claude") ->
                listOf("com.anthropic.claude")
            key.contains("perplexity") ->
                listOf("ai.perplexity.app.android")
            key.contains("copilot") ->
                listOf("com.microsoft.copilot")
            key.contains("gemini") ->
                listOf("com.google.android.apps.bard")
            key.contains("youtube music") || key.contains("yt music") ->
                listOf("com.google.android.apps.youtube.music")
            key.contains("youtube") || key == "yt" || key.contains("యూట్యూబ్") ->
                listOf("com.google.android.youtube")
            key.contains("spotify") ->
                listOf("com.spotify.music")
            key.contains("gmail") || key == "email" || key == "mail" ->
                listOf("com.google.android.gm")
            key.contains("maps") || key.contains("google maps") ->
                listOf("com.google.android.apps.maps")
            key.contains("chrome") || key.contains("browser") || key.contains("క్రోమ్") ->
                listOf("com.android.chrome")
            key.contains("google messages") ->
                listOf("com.google.android.apps.messaging", "com.samsung.android.messaging")
            isGenericSmsQuery(key) ->
                listOf("com.samsung.android.messaging", "com.google.android.apps.messaging")
            key == "dialer" || key == "phone" || key == "call" || key.contains("dialer") || key.contains("డయలర్") || key.contains("ఫోన్") ->
                listOf("com.samsung.android.dialer", "com.google.android.dialer", "com.android.dialer")
            key.contains("contact") || key.contains("కాంటాక్ట్") ->
                listOf("com.samsung.android.app.contacts", "com.google.android.contacts", "com.android.contacts")
            key.contains("camera") || key.contains("కెమెరా") ->
                listOf("com.sec.android.app.camera", "com.android.camera2", "com.google.android.GoogleCamera")
            key.contains("gallery") || key.contains("photo") || key.contains("గ్యాలరీ") ->
                listOf("com.sec.android.gallery3d", "com.google.android.apps.photos")
            key.contains("calculator") || key == "calc" ->
                listOf("com.sec.android.app.popupcalculator", "com.google.android.calculator")
            key.contains("clock") || key.contains("alarm") ->
                listOf("com.sec.android.app.clockpackage", "com.google.android.deskclock")
            key.contains("my files") || key == "files" || key.contains("file manager") ->
                listOf("com.sec.android.app.myfiles", "com.google.android.apps.nbu.files")
            key.contains("settings") || key.contains("సెట్టింగ్") ->
                listOf("com.android.settings")
            else -> emptyList()
        }
        if (known.isNotEmpty()) {
            // Never silently substitute an unrelated app when an explicit brand registry entry is missing!
            return known.firstOrNull { isPackageInstalled(it) }
        }
        if (key.contains("muse") || key.contains("మ్యూజ్")) {
            return findMuseApp()?.second
        }
        if (key.contains('.') && isPackageInstalled(key)) return key

        // Guard against short generic queries accidentally matching system packages like Samsung Messages.
        if (key.length < 3) return null
        val launcherApps = listLauncherApps()
            .filter { it.second != appContext.packageName }
        val exact = launcherApps.firstOrNull { (label, pkg, _) ->
            label.equals(key, ignoreCase = true) || pkg.equals(key, ignoreCase = true)
        }
        if (exact != null) return exact.second

        val wordRegex = Regex("\\b${Regex.escape(key)}\\b", RegexOption.IGNORE_CASE)
        val wordHit = launcherApps.firstOrNull { (label, _, _) ->
            wordRegex.containsMatchIn(label)
        }
        if (wordHit != null) return wordHit.second

        return if (key.length >= 4) {
            launcherApps.firstOrNull { (label, _, _) ->
                label.lowercase(Locale.ROOT).startsWith(key)
            }?.second
        } else {
            null
        }
    }

    fun isPackageInstalled(pkg: String): Boolean = runCatching {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            appContext.packageManager.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            appContext.packageManager.getPackageInfo(pkg, 0)
        }
        true
    }.getOrDefault(false)

    private fun systemFallbackIntent(normalizedKey: String): Intent? = when {
        normalizedKey == "dialer" || normalizedKey == "phone" || normalizedKey == "call" ||
            normalizedKey.contains("dialer") || normalizedKey.contains("డయలర్") || normalizedKey.contains("ఫోన్") ->
            Intent(Intent.ACTION_DIAL)
        normalizedKey.contains("contact") || normalizedKey.contains("కాంటాక్ట్") ->
            Intent(Intent.ACTION_VIEW, ContactsContract.Contacts.CONTENT_URI)
        normalizedKey.contains("camera") || normalizedKey.contains("కెమెరా") ->
            Intent(MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA)
        isGenericSmsQuery(normalizedKey) ->
            Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_MESSAGING)
        normalizedKey.contains("gallery") || normalizedKey.contains("photo") || normalizedKey.contains("గ్యాలరీ") ->
            Intent(Intent.ACTION_VIEW).setType("image/*")
        normalizedKey.contains("calculator") || normalizedKey == "calc" ->
            Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_CALCULATOR)
        normalizedKey == "browser" || normalizedKey == "chrome" ->
            Intent(Intent.ACTION_VIEW, Uri.parse("https://www.google.com"))
        normalizedKey == "settings" || normalizedKey.contains("సెట్టింగ్") ->
            Intent(android.provider.Settings.ACTION_SETTINGS)
        else -> null
    }

    fun openApp(appNameOrPackage: String): Map<String, Any?> {
        val raw = appNameOrPackage.trim()
        val key = normalizeAppQuery(raw)
        if (key.isEmpty()) {
            return mapOf("ok" to false, "status" to "EMPTY_APP_NAME", "reason" to "Please specify which app to open.")
        }
        if (key.contains("google flow") || key == "flow" || key.contains("labs.google") || raw.contains("గూగుల్ ఫ్లో")) {
            return launchGoogleFlowWorkflow("", null)
        }
        if (key.contains("muse") || raw.contains("మ్యూజ్")) {
            return launchMuseWorkflow(null)
        }
        val pkg = findInstalledPackage(raw)
        if (!pkg.isNullOrEmpty()) {
            val launch = appContext.packageManager.getLaunchIntentForPackage(pkg)
            if (launch != null) {
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
                val opened = runCatching { appContext.startActivity(launch); true }.getOrDefault(false)
                if (opened) {
                    var verifiedForeground = false
                    var observedPkg = ""
                    if (JarvisAccessibilityService.isBound()) {
                        var waited = 0
                        while (waited < 900) {
                            Thread.sleep(150)
                            waited += 150
                            observedPkg = JarvisAccessibilityService.activePackage
                            if (observedPkg == pkg) {
                                verifiedForeground = true
                                break
                            }
                        }
                    }
                    return mapOf(
                        "ok" to true,
                        "status" to if (verifiedForeground) "VERIFIED_FOREGROUND" else "LAUNCHED_AWAITING_ACTION",
                        "package" to pkg,
                        "observed_package" to observedPkg.ifBlank { null },
                        "verified_foreground" to verifiedForeground,
                        "reason" to if (verifiedForeground) {
                            "Opened and verified $appNameOrPackage ($pkg) in foreground."
                        } else if (JarvisAccessibilityService.isBound() && observedPkg.isNotEmpty() && observedPkg != pkg) {
                            "Requested $appNameOrPackage ($pkg), but Android reported $observedPkg in foreground."
                        } else {
                            "Opened $appNameOrPackage ($pkg)."
                        },
                    )
                }
            }
        }
        // Only fall back to exact matching standard Android system intents (never substitute Samsung Messages!).
        val fallback = systemFallbackIntent(key)?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (fallback != null && canResolveIntent(fallback)) {
            val opened = runCatching { appContext.startActivity(fallback); true }.getOrDefault(false)
            if (opened) {
                return mapOf(
                    "ok" to true,
                    "status" to "LAUNCHED_VIA_SYSTEM_INTENT",
                    "reason" to "Opened $appNameOrPackage using Android system intent.",
                )
            }
        }
        return mapOf(
            "ok" to false,
            "status" to "APP_NOT_INSTALLED",
            "reason" to "App '$appNameOrPackage' is not installed on this device (refused to substitute another app).",
        )
    }

    fun searchWeb(query: String): Map<String, Any?> {
        val q = query.trim()
        if (q.isEmpty()) return mapOf("ok" to false, "reason" to "Search query is empty.")
        val url = "https://www.google.com/search?q=${URLEncoder.encode(q, "UTF-8")}"
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
            if (isPackageInstalled("com.android.chrome")) setPackage("com.android.chrome")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val ok = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        return mapOf(
            "ok" to ok,
            "status" to if (ok) "SEARCH_OPENED" else "LAUNCH_FAILED",
            "reason" to if (ok) "Opened search for \"$q\"." else "Could not open browser for search.",
        )
    }

    fun openHttpsUrl(rawUrl: String): Map<String, Any?> {
        val clean = rawUrl.trim()
        if (!clean.startsWith("https://")) {
            return mapOf("ok" to false, "status" to "INVALID_URL", "reason" to "Only HTTPS URLs are allowed.")
        }
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(clean)).apply {
            if (isPackageInstalled("com.android.chrome")) setPackage("com.android.chrome")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val ok = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        return mapOf(
            "ok" to ok,
            "status" to if (ok) "URL_OPENED" else "LAUNCH_FAILED",
            "url" to clean,
            "reason" to if (ok) "Opened $clean in browser." else "Could not open browser for $clean.",
        )
    }

    fun playMediaSearch(query: String): Map<String, Any?> {
        val q = query.trim()
        if (q.isEmpty()) return mapOf("ok" to false, "reason" to "Media query is empty.")
        val ytUrl = "https://www.youtube.com/results?search_query=${URLEncoder.encode(q, "UTF-8")}"
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(ytUrl)).apply {
            if (isPackageInstalled("com.google.android.youtube")) {
                setPackage("com.google.android.youtube")
            } else if (isPackageInstalled("com.android.chrome")) {
                setPackage("com.android.chrome")
            }
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val ok = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        return mapOf(
            "ok" to ok,
            "status" to if (ok) "MEDIA_SEARCH_OPENED" else "LAUNCH_FAILED",
            "reason" to if (ok) "Opened media search for \"$q\"." else "Could not open media app.",
        )
    }

    /**
     * Intelligent Unicode-aware contact search supporting English, Telugu,
     * family relationship aliases (Mom/Mother/Amma/అమ్మ, Dad/Father/Nanna/నాన్న),
     * nicknames, partial names, token reordering, phonetic similarity, and
     * Levenshtein spelling tolerance strictly against real Android contacts.
     */
    fun resolveContacts(query: String): Map<String, Any?> {
        val cleaned = query.trim()
        if (cleaned.isEmpty()) {
            return mapOf("ok" to false, "reason" to "Contact name is empty.")
        }
        if (ContextCompat.checkSelfPermission(
                appContext,
                Manifest.permission.READ_CONTACTS,
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return mapOf(
                "ok" to false,
                "error_code" to "PERMISSION_REQUIRED",
                "reason" to "Contacts permission is needed to look up \"$cleaned\".",
            )
        }
        val searchTerms = expandFamilyAliases(cleaned)
        val lowerTerms = searchTerms.map { it.lowercase(Locale.ROOT) }
        val queryLow = cleaned.lowercase(Locale.ROOT)
        val queryTokens = queryLow.split(Regex("\\s+")).filter { it.isNotEmpty() }
        val queryPhonetics = lowerTerms.map { phoneticKey(it) }.filter { it.isNotEmpty() }.toSet()

        // Load real contact nicknames (contactId -> list of lowercase nicknames).
        val nicknamesByContact = mutableMapOf<String, MutableList<String>>()
        runCatching {
            val nickUri = ContactsContract.Data.CONTENT_URI
            val nickProj = arrayOf(
                ContactsContract.Data.CONTACT_ID,
                ContactsContract.CommonDataKinds.Nickname.NAME,
            )
            val nickSel = "${ContactsContract.Data.MIMETYPE} = ?"
            val nickArgs = arrayOf(ContactsContract.CommonDataKinds.Nickname.CONTENT_ITEM_TYPE)
            appContext.contentResolver.query(nickUri, nickProj, nickSel, nickArgs, null)?.use { c ->
                while (c.moveToNext()) {
                    val cid = c.getString(0).orEmpty()
                    val nick = c.getString(1)?.trim().orEmpty()
                    if (cid.isNotEmpty() && nick.isNotEmpty()) {
                        nicknamesByContact.getOrPut(cid) { mutableListOf() }.add(nick)
                    }
                }
            }
        }

        data class RankedContact(
            val name: String,
            val phone: String,
            val score: Int,
            val reason: String,
        )

        val rankedByPhone = mutableMapOf<String, RankedContact>()
        val uri = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
        val projection = arrayOf(
            ContactsContract.CommonDataKinds.Phone.CONTACT_ID,
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.NUMBER,
        )
        runCatching {
            var scanned = 0
            appContext.contentResolver.query(uri, projection, null, null, null)?.use { c ->
                while (c.moveToNext() && scanned < 5000) {
                    scanned++
                    val contactId = c.getString(0).orEmpty()
                    val name = c.getString(1)?.trim().orEmpty()
                    val num = c.getString(2)?.replace(Regex("[^0-9+]"), "").orEmpty()
                    val digitsOnly = num.filter { it.isDigit() }
                    if (name.isEmpty() || digitsOnly.length < 7) continue

                    val nicknames = nicknamesByContact[contactId].orEmpty()
                    val candidateNames = (listOf(name) + nicknames).map { it.lowercase(Locale.ROOT) }
                    var bestScore = 0
                    var bestReason = ""

                    for (cand in candidateNames) {
                        val candTokens = cand.split(Regex("[\\s._-]+")).filter { it.isNotEmpty() }
                        val candPhonetic = phoneticKey(cand)

                        val (sc, rsn) = when {
                            cand == queryLow -> 100 to "exact"
                            cand in lowerTerms -> 97 to "family_alias"
                            lowerTerms.any { cand.startsWith("$it ") || cand.startsWith(it) } -> 88 to "prefix"
                            candTokens.any { it in lowerTerms } -> 85 to "token"
                            lowerTerms.any { it.length >= 3 && cand.contains(it) } -> 78 to "partial"
                            queryTokens.size > 1 && queryTokens.all { qt -> candTokens.any { ct -> ct.contains(qt) } } ->
                                82 to "all_tokens"
                            candPhonetic.isNotEmpty() && candPhonetic in queryPhonetics -> 76 to "phonetic"
                            candTokens.any { ct -> phoneticKey(ct) in queryPhonetics } -> 72 to "token_phonetic"
                            else -> {
                                var fuzzyBest = 0.0
                                for (t in lowerTerms) {
                                    if (t.length < 3) continue
                                    fuzzyBest = maxOf(fuzzyBest, stringSimilarity(t, cand))
                                    for (ct in candTokens) {
                                        if (ct.length >= 3) {
                                            fuzzyBest = maxOf(fuzzyBest, stringSimilarity(t, ct))
                                        }
                                    }
                                }
                                if (fuzzyBest >= 0.56) {
                                    (fuzzyBest * 75).toInt().coerceIn(45, 71) to "similar"
                                } else {
                                    0 to ""
                                }
                            }
                        }
                        if (sc > bestScore) {
                            bestScore = sc
                            bestReason = rsn
                        }
                    }

                    if (bestScore >= 45) {
                        val normKey = if (digitsOnly.length >= 10) digitsOnly.takeLast(10) else digitsOnly
                        val prev = rankedByPhone[normKey]
                        if (prev == null || bestScore > prev.score) {
                            rankedByPhone[normKey] = RankedContact(name, num, bestScore, bestReason)
                        }
                    }
                }
            }
        }.onFailure {
            return mapOf("ok" to false, "reason" to "Failed to query contacts: ${it.message}")
        }

        val sorted = rankedByPhone.values.sortedWith(
            compareByDescending<RankedContact> { it.score }.thenBy { it.name.lowercase(Locale.ROOT) },
        )
        val topScore = sorted.firstOrNull()?.score ?: 0
        // If strong exact/alias matches exist, hide noisy weak tail matches.
        val filtered = if (topScore >= 90) {
            sorted.filter { it.score >= 82 }
        } else {
            sorted
        }.take(8)

        val ambiguous = filtered.size > 1 && (
            filtered[0].score < 90 || (filtered[0].score - filtered[1].score) <= 10
        )
        val matches = filtered.map {
            mapOf(
                "name" to it.name,
                "phone" to it.phone,
                "score" to it.score,
                "match_reason" to it.reason,
            )
        }
        return mapOf(
            "ok" to true,
            "matches" to matches,
            "count" to matches.size,
            "exact_match" to (filtered.isNotEmpty() && filtered.first().score >= 95),
            "ambiguous" to ambiguous,
            "searched_aliases" to searchTerms,
        )
    }

    private fun phoneticKey(raw: String): String {
        val clean = raw.lowercase(Locale.ROOT).replace(Regex("[^a-z]"), "")
        if (clean.isEmpty()) return raw.lowercase(Locale.ROOT).trim()
        val mapped = clean
            .replace("ph", "f")
            .replace("bh", "b")
            .replace("dh", "d")
            .replace("kh", "k")
            .replace("gh", "g")
            .replace("th", "t")
            .replace("sh", "s")
            .replace("ee", "i")
            .replace("oo", "u")
            .replace("aa", "a")
            .replace("ck", "k")
            .replace("z", "s")
            .replace("w", "v")
            .replace("y", "i")
        val sb = StringBuilder()
        var prev = '\u0000'
        for ((idx, ch) in mapped.withIndex()) {
            if (ch == prev) continue
            prev = ch
            if (idx == 0 || ch !in "aeiouh") sb.append(ch)
        }
        return sb.toString()
    }

    private fun stringSimilarity(a: String, b: String): Double {
        if (a == b) return 1.0
        if (a.isEmpty() || b.isEmpty()) return 0.0
        val maxLen = maxOf(a.length, b.length)
        if (kotlin.math.abs(a.length - b.length).toDouble() / maxLen > 0.5) return 0.0
        val dp = IntArray(b.length + 1) { it }
        for (i in 1..a.length) {
            var prevDiag = dp[0]
            dp[0] = i
            for (j in 1..b.length) {
                val temp = dp[j]
                val cost = if (a[i - 1] == b[j - 1]) 0 else 1
                dp[j] = minOf(dp[j] + 1, dp[j - 1] + 1, prevDiag + cost)
                prevDiag = temp
            }
        }
        return 1.0 - (dp[b.length].toDouble() / maxLen.toDouble())
    }

    private fun expandFamilyAliases(query: String): List<String> {
        val low = query.trim().lowercase(Locale.ROOT)
        val groups = listOf(
            listOf("mom", "mother", "amma", "mummy", "mum", "అమ్మ", "ammagaru"),
            listOf("dad", "father", "nanna", "appa", "papa", "నాన్న", "nannagaru"),
            listOf("bro", "brother", "anna", "thammudu", "అన్న", "తమ్ముడు"),
            listOf("sis", "sister", "akka", "chelli", "అక్క", "చెల్లి"),
        )
        val matched = groups.firstOrNull { g -> g.any { it == low } }
        return matched ?: listOf(query.trim())
    }

    fun executeWhatsAppWorkflow(
        contactName: String,
        phoneNumber: String,
        messageBody: String,
        autoSendAuthorized: Boolean,
    ): Map<String, Any?> {
        val body = messageBody.trim()
        val rawDigits = phoneNumber.filter { it.isDigit() }
        val normalizedPhone = when {
            rawDigits.length == 11 && rawDigits.startsWith("0") && rawDigits[1] in '6'..'9' ->
                "91${rawDigits.substring(1)}"
            rawDigits.length == 10 && rawDigits[0] in '6'..'9' ->
                "91$rawDigits"
            else -> rawDigits
        }
        if (normalizedPhone.length < 7 || body.isEmpty()) {
            return mapOf(
                "ok" to false,
                "status" to "INVALID_INPUT",
                "delivery_state" to "FAILED_OR_BLOCKED",
                "verified_sent" to false,
                "reason" to "Resolved phone number (>=7 digits) and non-empty message are required.",
            )
        }
        val waPkg = when {
            isPackageInstalled("com.whatsapp") -> "com.whatsapp"
            isPackageInstalled("com.whatsapp.w4b") -> "com.whatsapp.w4b"
            else -> return mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "delivery_state" to "FAILED_OR_BLOCKED",
                "verified_sent" to false,
                "reason" to "WhatsApp is not installed on this device.",
            )
        }

        val encoded = URLEncoder.encode(body, "UTF-8")
        val uri = Uri.parse("https://api.whatsapp.com/send?phone=$normalizedPhone&text=$encoded")
        val intent = Intent(Intent.ACTION_VIEW, uri).apply {
            setPackage(waPkg)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val started = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        if (!started) {
            return mapOf(
                "ok" to false,
                "status" to "LAUNCH_FAILED",
                "delivery_state" to "FAILED_OR_BLOCKED",
                "verified_sent" to false,
                "reason" to "Could not open WhatsApp chat.",
            )
        }

        if (!autoSendAuthorized) {
            return mapOf(
                "ok" to true,
                "status" to "DRAFT_READY_IN_WHATSAPP",
                "delivery_state" to "DRAFTED",
                "verified_sent" to false,
                "reason" to "Opened WhatsApp chat for \"$contactName\" with your message ready. Tap Send to confirm.",
            )
        }
        if (!JarvisAccessibilityService.isBound()) {
            return mapOf(
                "ok" to true,
                "status" to "DRAFT_READY_NO_ACCESSIBILITY",
                "delivery_state" to "HANDED_OFF",
                "verified_sent" to false,
                "reason" to "Opened WhatsApp chat for \"$contactName\". Enable Device Control in Settings to verify recipient and send automatically.",
            )
        }
        if (JarvisAccessibilityService.automationPaused) {
            return mapOf(
                "ok" to true,
                "status" to "DRAFT_READY_PAUSED",
                "delivery_state" to "DRAFTED",
                "verified_sent" to false,
                "reason" to "Automation is paused; opened WhatsApp chat for \"$contactName\" without sending.",
            )
        }

        // Wait for WhatsApp chat to settle and verify top header bar ONLY (prevents message-body spoofing).
        var headerMatch = false
        val expectedFull = contactName.trim().lowercase(Locale.ROOT)
        val expectedTokens = expectedFull
            .split(Regex("\\s+"))
            .map { it.trim() }
            .filter { it.length >= 2 }
        val maxHeaderY = (appContext.resources.displayMetrics.heightPixels * 0.22f).toInt().coerceAtLeast(220)
        for (attempt in 0..2) {
            Thread.sleep(if (attempt == 0) 1100L else 600L)
            val inspection = JarvisAccessibilityService.inspectScreen()
            if (inspection["ok"] != true) continue
            val activePkg = inspection["active_package"]?.toString().orEmpty()
            if (activePkg != waPkg) continue
            @Suppress("UNCHECKED_CAST")
            val elements = inspection["elements"] as? List<Map<String, Any?>> ?: emptyList()
            headerMatch = expectedFull.isNotEmpty() && elements.any { el ->
                val centerY = (el["center_y"] as? Number)?.toInt() ?: Int.MAX_VALUE
                if (centerY > maxHeaderY) return@any false
                val txt = (el["text"] as? String).orEmpty().lowercase(Locale.ROOT)
                val desc = (el["content_desc"] as? String).orEmpty().lowercase(Locale.ROOT)
                val matchesFull = txt.contains(expectedFull) || desc.contains(expectedFull)
                val matchesTokens = expectedTokens.isNotEmpty() &&
                    expectedTokens.all { tok -> txt.contains(tok) || desc.contains(tok) }
                matchesFull || matchesTokens
            }
            if (headerMatch) break
        }
        if (!headerMatch) {
            return mapOf(
                "ok" to false,
                "status" to "SAFETY_BLOCKED_HEADER_MISMATCH",
                "delivery_state" to "FAILED_OR_BLOCKED",
                "verified_sent" to false,
                "reason" to "Safety check blocked auto-send: WhatsApp conversation header did not confirm recipient \"$contactName\".",
            )
        }

        // If intent prefill didn't populate the box, type the message explicitly (supporting both WhatsApp hints).
        val clickResult = JarvisAccessibilityService.clickText("Send")
        var sent = clickResult["ok"] == true && clickResult["ui_changed"] == true
        if (!sent) {
            val typedPrimary = JarvisAccessibilityService.typeText("Type a message", body)
            if (typedPrimary["ok"] != true) {
                JarvisAccessibilityService.typeText("Message", body)
            }
            val retrySend = JarvisAccessibilityService.clickText("Send")
            sent = retrySend["ok"] == true && retrySend["ui_changed"] == true
        }
        return mapOf(
            "ok" to sent,
            "status" to if (sent) "VERIFIED_SENT" else "SEND_UNVERIFIED",
            "delivery_state" to if (sent) "SENT_VERIFIED" else "HANDED_OFF",
            "verified_sent" to sent,
            "reason" to if (sent) {
                "Sent and verified WhatsApp message to \"$contactName\"."
            } else {
                "Chat verified for \"$contactName\", but Send could not be confirmed automatically."
            },
        )
    }

    /**
     * Opens the user's SMS app via ACTION_SENDTO (`smsto:`) with prefilled text.
     * Never bypasses OS/app safeguards and never claims the SMS was sent.
     */
    fun openSmsDraft(
        phoneNumber: String,
        contactName: String,
        body: String,
    ): Map<String, Any?> {
        val cleaned = phoneNumber.replace(Regex("[^0-9+]"), "")
        if (cleaned.length < 7) {
            return mapOf(
                "ok" to false,
                "status" to "INVALID_PHONE",
                "delivery_state" to "FAILED_OR_BLOCKED",
                "verified_sent" to false,
                "reason" to "No valid phone number resolved for SMS to \"$contactName\".",
            )
        }
        val intent = Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:$cleaned")).apply {
            putExtra("sms_body", body)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val started = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        return if (started) {
            mapOf(
                "ok" to true,
                "status" to "SMS_DRAFT_OPENED",
                "delivery_state" to "HANDED_OFF",
                "verified_sent" to false,
                "reason" to "Opened SMS draft to \"$contactName\" ($cleaned). Tap Send in Messages to confirm.",
            )
        } else {
            mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "delivery_state" to "FAILED_OR_BLOCKED",
                "verified_sent" to false,
                "reason" to "No SMS messaging app is available on this device.",
            )
        }
    }

    fun getLatestProduct(): Map<String, Any?> {
        if (!latestProductMetaFile.exists()) {
            return mapOf("ok" to false, "reason" to "No real product fetched yet.")
        }
        return runCatching {
            val obj = JSONObject(latestProductMetaFile.readText(Charsets.UTF_8))
            mapOf(
                "ok" to true,
                "url" to obj.optString("url"),
                "title" to obj.optString("title"),
                "price" to obj.optString("price"),
                "currency" to obj.optString("currency"),
                "local_image_filename" to obj.optString("local_image_filename").ifBlank { null },
            )
        }.getOrElse { mapOf("ok" to false, "reason" to "Could not read cached product metadata.") }
    }

    private fun resolveWorkspaceImage(requestedName: String?): File? {
        if (!requestedName.isNullOrBlank()) {
            val explicit = File(workspaceDir, File(requestedName).name)
            if (explicit.exists() && explicit.length() > 100) return explicit
        }
        // Automatically reuse latest fetched real product image if available.
        val meta = getLatestProduct()
        val cachedName = meta["local_image_filename"] as? String
        if (!cachedName.isNullOrBlank()) {
            val file = File(workspaceDir, File(cachedName).name)
            if (file.exists() && file.length() > 100) return file
        }
        return null
    }

    /** Launches real Canva app with real product image & brief staged. Never substitutes internal generator. */
    fun launchCanvaWorkflow(brief: String, productImageName: String?): Map<String, Any?> {
        val pkg = findInstalledPackage("canva")
        if (pkg == null) {
            return mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "reason" to "Canva is not installed on this device. Install Canva to continue there — JARVIS X will not substitute an internal generator.",
            )
        }
        stageClipboard("JARVIS X Canva Brief", brief)
        val imgFile = resolveWorkspaceImage(productImageName)
        val intent = if (imgFile != null) {
            val uri = FileProvider.getUriForFile(
                appContext,
                "${appContext.packageName}.fileprovider",
                imgFile,
            )
            Intent(Intent.ACTION_SEND).apply {
                type = "image/*"
                setPackage(pkg)
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_TEXT, brief)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        } else {
            appContext.packageManager.getLaunchIntentForPackage(pkg)
                ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                ?: return mapOf("ok" to false, "status" to "LAUNCH_FAILED", "reason" to "Could not launch Canva.")
        }
        val started = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        return if (started) {
            mapOf(
                "ok" to true,
                "status" to "OPENED_EXTERNAL_AWAITING_EXPORT",
                "started_at_ms" to System.currentTimeMillis(),
                "used_real_product_image" to (imgFile != null),
                "product_image_filename" to imgFile?.name,
                "reason" to "Opened Canva with your brief copied to clipboard${if (imgFile != null) " and real product photo attached (${imgFile.name})" else ""}. Export when ready, then tap Verify Export.",
            )
        } else {
            mapOf("ok" to false, "status" to "LAUNCH_FAILED", "reason" to "Canva could not be opened on this device.")
        }
    }

    /** Opens Google Flow in Chrome, stages prompt on clipboard, and attempts Accessibility prompt insertion if bound. */
    fun launchGoogleFlowWorkflow(prompt: String, customUrl: String?): Map<String, Any?> {
        stageClipboard("JARVIS X Google Flow Prompt", prompt)
        val targetUrl = customUrl?.takeIf { it.startsWith("https://") } ?: DEFAULT_GOOGLE_FLOW_URL
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(targetUrl)).apply {
            if (isPackageInstalled("com.android.chrome")) setPackage("com.android.chrome")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val started = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        if (!started) {
            return mapOf(
                "ok" to false,
                "status" to "LAUNCH_FAILED",
                "reason" to "Prompt copied to clipboard, but Chrome/browser could not be launched cleanly.",
            )
        }

        var promptStagedInUi = false
        if (JarvisAccessibilityService.isBound() && !JarvisAccessibilityService.automationPaused && prompt.isNotBlank()) {
            Thread.sleep(1600)
            val typed = JarvisAccessibilityService.typeText("Describe", prompt)
            promptStagedInUi = typed["ok"] == true
        }

        return mapOf(
            "ok" to true,
            "status" to "OPENED_EXTERNAL_AWAITING_EXPORT",
            "started_at_ms" to System.currentTimeMillis(),
            "url" to targetUrl,
            "prompt_staged_in_ui" to promptStagedInUi,
            "reason" to if (promptStagedInUi) {
                "Opened Google Flow and staged your prompt in the input box. Generate & download your clip in Flow, then tap Verify Export."
            } else {
                "Opened Google Flow in Chrome with your prompt copied to clipboard. Sign in if prompted, paste and generate your clip, then tap Verify Export."
            },
        )
    }

    /** Opens real CapCut app with optional exported video(s), user media, OR real product image staged. Never substitutes internal renderer. */
    fun launchCapCutWorkflow(
        brief: String,
        videoFilename: String?,
        extraMediaFilenames: List<String> = emptyList(),
    ): Map<String, Any?> {
        val pkg = findInstalledPackage("capcut")
        if (pkg == null) {
            return mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "reason" to "CapCut is not installed on this device. Install CapCut to edit there — JARVIS X will not substitute an internal generator.",
            )
        }
        stageClipboard("JARVIS X CapCut Edit Brief", brief)
        val requestedFiles = (listOfNotNull(videoFilename) + extraMediaFilenames)
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .map { File(workspaceDir, File(it).name) }
            .filter { it.exists() && it.length() > 100 }
            .distinctBy { it.name }
        val mediaFiles = if (requestedFiles.isNotEmpty()) {
            requestedFiles
        } else {
            listOfNotNull(resolveWorkspaceImage(null))
        }
        val intent = if (mediaFiles.size > 1) {
            val uris = ArrayList<Uri>(mediaFiles.map {
                FileProvider.getUriForFile(appContext, "${appContext.packageName}.fileprovider", it)
            })
            val allImages = mediaFiles.all {
                it.extension.lowercase(Locale.ROOT) in listOf("jpg", "jpeg", "png", "webp")
            }
            val allVideos = mediaFiles.all {
                it.extension.lowercase(Locale.ROOT) in listOf("mp4", "mov", "mkv", "webm")
            }
            Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                type = when {
                    allImages -> "image/*"
                    allVideos -> "video/*"
                    else -> "*/*"
                }
                setPackage(pkg)
                putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        } else if (mediaFiles.size == 1) {
            val mediaFile = mediaFiles.first()
            val isImage = mediaFile.extension.lowercase(Locale.ROOT) in listOf("jpg", "jpeg", "png", "webp")
            val uri = FileProvider.getUriForFile(
                appContext,
                "${appContext.packageName}.fileprovider",
                mediaFile,
            )
            Intent(Intent.ACTION_SEND).apply {
                type = if (isImage) "image/*" else "video/*"
                setPackage(pkg)
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        } else {
            appContext.packageManager.getLaunchIntentForPackage(pkg)
                ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                ?: return mapOf("ok" to false, "status" to "LAUNCH_FAILED", "reason" to "Could not launch CapCut.")
        }
        val started = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        return if (started) {
            mapOf(
                "ok" to true,
                "status" to "OPENED_EXTERNAL_AWAITING_EXPORT",
                "started_at_ms" to System.currentTimeMillis(),
                "used_real_product_media" to mediaFiles.isNotEmpty(),
                "media_count" to mediaFiles.size,
                "media_filename" to mediaFiles.firstOrNull()?.name,
                "reason" to "Opened CapCut with your editing brief on clipboard${if (mediaFiles.isNotEmpty()) " and ${mediaFiles.size} media file(s) attached (${mediaFiles.joinToString(", ") { it.name }})" else ""}. Export your video in CapCut, then tap Verify Export.",
            )
        } else {
            mapOf("ok" to false, "status" to "LAUNCH_FAILED", "reason" to "CapCut could not be opened on this device.")
        }
    }

    /** Detects real newly exported images/videos in MediaStore (works with GRANTED or PARTIAL_GRANTED). */
    fun scanRecentExports(sinceEpochMs: Long): Map<String, Any?> {
        val permState = PermissionStateMachine(appContext).mediaAccessState(null)
        if (permState == PermissionStateMachine.STATE_DENIED_CAN_ASK ||
            permState == PermissionStateMachine.STATE_PERMANENTLY_DENIED
        ) {
            return mapOf(
                "ok" to false,
                "error_code" to "PERMISSION_REQUIRED",
                "reason" to "Photos & Videos permission is needed to verify newly exported files.",
            )
        }
        val sinceSec = sinceEpochMs / 1000L
        val found = mutableListOf<Map<String, Any?>>()
        scanMediaUri(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, "video", sinceSec, found)
        scanMediaUri(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "image", sinceSec, found)
        found.sortByDescending { (it["date_added_ms"] as? Long) ?: 0L }
        return mapOf(
            "ok" to true,
            "verified" to found.isNotEmpty(),
            "permission_state" to permState,
            "count" to found.size,
            "exports" to found.take(10),
            "reason" to when {
                found.isNotEmpty() -> {
                    val newest = found.first()
                    "Verified export: ${newest["name"]} (${newest["size_bytes"]} bytes)."
                }
                permState == PermissionStateMachine.STATE_PARTIAL_GRANTED ->
                    "No newly exported file visible under partial media access. Grant full Photos & Videos access in App Info if needed."
                else -> "No newly exported media file detected yet since workflow started."
            },
        )
    }

    private fun scanMediaUri(
        uri: Uri,
        kind: String,
        sinceSec: Long,
        out: MutableList<Map<String, Any?>>,
    ) {
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_ADDED,
            MediaStore.MediaColumns.MIME_TYPE,
        )
        val selection = "${MediaStore.MediaColumns.DATE_ADDED} >= ?"
        val args = arrayOf(sinceSec.toString())
        runCatching {
            appContext.contentResolver.query(uri, projection, selection, args, "${MediaStore.MediaColumns.DATE_ADDED} DESC")?.use { c ->
                while (c.moveToNext() && out.size < 20) {
                    val id = c.getLong(0)
                    val name = c.getString(1).orEmpty()
                    val size = c.getLong(2)
                    val dateSec = c.getLong(3)
                    val mime = c.getString(4).orEmpty()
                    if (size > 0) {
                        out.add(
                            mapOf(
                                "kind" to kind,
                                "name" to name,
                                "size_bytes" to size,
                                "mime_type" to mime,
                                "date_added_ms" to dateSec * 1000L,
                                "uri" to ContentUris.withAppendedId(uri, id).toString(),
                            )
                        )
                    }
                }
            }
        }
    }

    /** HTTPS-only storefront fetch supporting JSON-LD @graph/arrays, HTML entity decoding, and relative image URLs. */
    fun fetchProductFromUrl(rawUrl: String): Map<String, Any?> {
        val cleanUrl = rawUrl.trim()
        if (!cleanUrl.startsWith("https://")) {
            return mapOf("ok" to false, "reason" to "Please provide an HTTPS storefront/product URL.")
        }
        return runCatching {
            val baseUri = Uri.parse(cleanUrl)
            var conn: HttpURLConnection? = null
            val code: Int
            val html: String
            try {
                conn = (URL(cleanUrl).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 10_000
                    readTimeout = 10_000
                    instanceFollowRedirects = true
                    setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14) JARVIS-X/1.1")
                }
                code = conn.responseCode
                if (code !in 200..299) {
                    return mapOf("ok" to false, "reason" to "Storefront returned HTTP $code.")
                }
                html = conn.inputStream.bufferedReader().use { it.readText().take(300_000) }
            } finally {
                runCatching { conn?.disconnect() }
            }

            var title = decodeEntities(
                extractMeta(html, "og:title")
                    ?: Regex("<title[^>]*>(.*?)</title>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
                        .find(html)?.groupValues?.getOrNull(1)?.trim()
                    ?: ""
            )
            var imageUrl = resolveUrl(baseUri, decodeEntities(extractMeta(html, "og:image") ?: ""))
            var price = extractMeta(html, "product:price:amount") ?: ""
            var currency = extractMeta(html, "product:price:currency") ?: ""
            var description = decodeEntities(extractMeta(html, "og:description") ?: extractMeta(html, "description") ?: "")

            // Inspect JSON-LD blocks including arrays and @graph structures (Shopify, Fourthwall, WooCommerce).
            val ldMatches = Regex(
                """<script[^>]*type=["']application/ld\+json["'][^>]*>(.*?)</script>""",
                setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL),
            ).findAll(html)
            for (m in ldMatches) {
                val jsonText = m.groupValues[1].trim()
                val candidates = flattenJsonLdObjects(jsonText)
                val productObj = candidates.firstOrNull {
                    it.optString("@type").contains("Product", ignoreCase = true)
                } ?: continue
                if (productObj.optString("name").isNotBlank()) title = decodeEntities(productObj.optString("name"))
                if (productObj.optString("description").isNotBlank()) {
                    description = decodeEntities(productObj.optString("description"))
                }
                val imgField: Any? = productObj.opt("image")
                val rawImg = when (imgField) {
                    is String -> imgField
                    is JSONArray -> imgField.optString(0)
                    is JSONObject -> imgField.optString("url")
                    null -> ""
                    else -> ""
                }
                val resolved = resolveUrl(baseUri, rawImg)
                if (resolved.startsWith("https://")) imageUrl = resolved
                val offers: Any? = productObj.opt("offers")
                val offerObj = when (offers) {
                    is JSONObject -> offers
                    is JSONArray -> offers.optJSONObject(0)
                    null -> null
                    else -> null
                }
                if (offerObj != null) {
                    if (offerObj.optString("price").isNotBlank()) price = offerObj.optString("price")
                    if (offerObj.optString("priceCurrency").isNotBlank()) currency = offerObj.optString("priceCurrency")
                }
                break
            }

            if (title.isBlank() && imageUrl.isBlank()) {
                return mapOf("ok" to false, "reason" to "Could not extract real product details from that page.")
            }

            var localImageFilename: String? = null
            if (imageUrl.startsWith("https://")) {
                var imgConn: HttpURLConnection? = null
                try {
                    imgConn = (URL(imageUrl).openConnection() as HttpURLConnection).apply {
                        connectTimeout = 10_000
                        readTimeout = 10_000
                        instanceFollowRedirects = true
                    }
                    if (imgConn.responseCode in 200..299) {
                        val ext = when {
                            imgConn.contentType?.contains("png") == true -> "png"
                            imgConn.contentType?.contains("webp") == true -> "webp"
                            else -> "jpg"
                        }
                        val target = File(workspaceDir, "product_${System.currentTimeMillis()}.$ext")
                        val maxBytes = 10L * 1024L * 1024L
                        var total = 0L
                        var overflow = false
                        imgConn.inputStream.use { input ->
                            target.outputStream().use { output ->
                                val buf = ByteArray(8192)
                                while (true) {
                                    val n = input.read(buf)
                                    if (n <= 0) break
                                    total += n
                                    if (total > maxBytes) {
                                        overflow = true
                                        break
                                    }
                                    output.write(buf, 0, n)
                                }
                            }
                        }
                        if (!overflow && target.length() > 100) {
                            localImageFilename = target.name
                        } else {
                            runCatching { target.delete() }
                        }
                    }
                } finally {
                    runCatching { imgConn?.disconnect() }
                }
            }

            val meta = JSONObject()
                .put("url", cleanUrl)
                .put("title", title.take(180))
                .put("description", description.take(500))
                .put("price", price)
                .put("currency", currency)
                .put("image_url", imageUrl)
                .put("local_image_filename", localImageFilename.orEmpty())
            latestProductMetaFile.writeText(meta.toString(), Charsets.UTF_8)

            mapOf(
                "ok" to true,
                "url" to cleanUrl,
                "title" to title.take(180),
                "description" to description.take(500),
                "price" to price,
                "currency" to currency,
                "image_url" to imageUrl,
                "local_image_filename" to localImageFilename,
            )
        }.getOrElse { err ->
            mapOf("ok" to false, "reason" to "Product fetch failed: ${err.message ?: "network error"}")
        }
    }

    private fun flattenJsonLdObjects(raw: String): List<JSONObject> {
        val out = mutableListOf<JSONObject>()
        runCatching {
            if (raw.startsWith("[")) {
                val arr = JSONArray(raw)
                for (i in 0 until arr.length()) arr.optJSONObject(i)?.let { out.add(it) }
            } else {
                val obj = JSONObject(raw)
                out.add(obj)
                val graph = obj.optJSONArray("@graph")
                if (graph != null) {
                    for (i in 0 until graph.length()) graph.optJSONObject(i)?.let { out.add(it) }
                }
            }
        }
        return out
    }

    private fun resolveUrl(base: Uri, candidate: String): String {
        val trimmed = candidate.trim()
        if (trimmed.isEmpty()) return ""
        if (trimmed.startsWith("https://")) return trimmed
        if (trimmed.startsWith("//")) return "https:$trimmed"
        if (trimmed.startsWith("/")) {
            val host = base.host ?: return ""
            return "https://$host$trimmed"
        }
        return ""
    }

    private fun decodeEntities(text: String): String = text
        .replace("&amp;", "&")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&apos;", "'")
        .replace("&lt;", "<")
        .replace("&gt;", ">")

    private fun extractMeta(html: String, key: String): String? {
        val escaped = Regex.escape(key)
        val p1 = Regex(
            """<meta[^>]+(?:property|name)=["']$escaped["'][^>]+content=["']([^"']+)["']""",
            RegexOption.IGNORE_CASE,
        )
        val p2 = Regex(
            """<meta[^>]+content=["']([^"']+)["'][^>]+(?:property|name)=["']$escaped["']""",
            RegexOption.IGNORE_CASE,
        )
        return (p1.find(html) ?: p2.find(html))?.groupValues?.getOrNull(1)?.trim()
    }

    /** Launches real Adobe Express app with brief & optional real product image. Never substitutes internal generator. */
    fun launchAdobeExpressWorkflow(brief: String, productImageName: String?): Map<String, Any?> {
        val pkg = if (isPackageInstalled("com.adobe.spark.post")) {
            "com.adobe.spark.post"
        } else {
            findInstalledPackage("adobe express")
        }
        if (pkg == null) {
            return mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "reason" to "Adobe Express is not installed on this device. Install Adobe Express to continue there — JARVIS X will not substitute an internal generator.",
            )
        }
        stageClipboard("JARVIS X Adobe Express Brief", brief)
        val imgFile = resolveWorkspaceImage(productImageName)
        val intent = if (imgFile != null) {
            val uri = FileProvider.getUriForFile(
                appContext,
                "${appContext.packageName}.fileprovider",
                imgFile,
            )
            Intent(Intent.ACTION_SEND).apply {
                type = "image/*"
                setPackage(pkg)
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_TEXT, brief)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        } else {
            appContext.packageManager.getLaunchIntentForPackage(pkg)
                ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                ?: return mapOf("ok" to false, "status" to "LAUNCH_FAILED", "reason" to "Could not launch Adobe Express.")
        }
        val started = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        return if (started) {
            mapOf(
                "ok" to true,
                "status" to "OPENED_EXTERNAL_AWAITING_EXPORT",
                "started_at_ms" to System.currentTimeMillis(),
                "used_real_product_image" to (imgFile != null),
                "product_image_filename" to imgFile?.name,
                "reason" to "Opened Adobe Express with brief on clipboard${if (imgFile != null) " and real product photo (${imgFile.name})" else ""}. Export when ready, then tap Verify Export.",
            )
        } else {
            mapOf("ok" to false, "status" to "LAUNCH_FAILED", "reason" to "Adobe Express could not be opened on this device.")
        }
    }

    /** Safe dialer handoff (uses ACTION_DIAL — no dangerous CALL_PHONE permission needed). */
    fun dialContact(phoneNumber: String, displayName: String?): Map<String, Any?> {
        val cleaned = phoneNumber.replace(Regex("[^0-9+*#]"), "")
        if (cleaned.count { it.isDigit() } < 3) {
            return mapOf("ok" to false, "reason" to "Valid phone number is required to open the dialer.")
        }
        val intent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:$cleaned")).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val ok = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        return mapOf(
            "ok" to ok,
            "status" to if (ok) "DIALER_OPENED" else "DIAL_FAILED",
            "reason" to if (ok) {
                "Opened phone dialer for ${displayName?.ifBlank { cleaned } ?: cleaned}. Tap Call to place the call."
            } else {
                "Could not open the phone dialer."
            },
        )
    }

    /** Dispatches standard media playback / volume commands without extra permissions. */
    fun controlMedia(action: String): Map<String, Any?> {
        val am = appContext.getSystemService(Context.AUDIO_SERVICE) as? android.media.AudioManager
            ?: return mapOf("ok" to false, "reason" to "AudioManager unavailable.")
        val normalized = action.trim().lowercase(Locale.ROOT)
        return when (normalized) {
            "volume_up" -> {
                am.adjustStreamVolume(
                    android.media.AudioManager.STREAM_MUSIC,
                    android.media.AudioManager.ADJUST_RAISE,
                    android.media.AudioManager.FLAG_SHOW_UI,
                )
                mapOf("ok" to true, "action" to normalized, "reason" to "Increased media volume.")
            }
            "volume_down" -> {
                am.adjustStreamVolume(
                    android.media.AudioManager.STREAM_MUSIC,
                    android.media.AudioManager.ADJUST_LOWER,
                    android.media.AudioManager.FLAG_SHOW_UI,
                )
                mapOf("ok" to true, "action" to normalized, "reason" to "Lowered media volume.")
            }
            "mute" -> {
                am.adjustStreamVolume(
                    android.media.AudioManager.STREAM_MUSIC,
                    android.media.AudioManager.ADJUST_TOGGLE_MUTE,
                    android.media.AudioManager.FLAG_SHOW_UI,
                )
                mapOf("ok" to true, "action" to normalized, "reason" to "Toggled media mute.")
            }
            else -> {
                val keyCode = when (normalized) {
                    "pause" -> android.view.KeyEvent.KEYCODE_MEDIA_PAUSE
                    "play", "resume" -> android.view.KeyEvent.KEYCODE_MEDIA_PLAY
                    "toggle", "play_pause" -> android.view.KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
                    "next", "skip" -> android.view.KeyEvent.KEYCODE_MEDIA_NEXT
                    "previous", "prev" -> android.view.KeyEvent.KEYCODE_MEDIA_PREVIOUS
                    else -> return mapOf("ok" to false, "reason" to "Unsupported media action: $action")
                }
                val wasPlaying = am.isMusicActive
                am.dispatchMediaKeyEvent(android.view.KeyEvent(android.view.KeyEvent.ACTION_DOWN, keyCode))
                am.dispatchMediaKeyEvent(android.view.KeyEvent(android.view.KeyEvent.ACTION_UP, keyCode))
                val checkState = normalized in listOf("pause", "play", "resume", "toggle", "play_pause")
                if (checkState) {
                    Thread.sleep(180L)
                }
                val isPlayingAfter = am.isMusicActive
                val stateVerified = when (normalized) {
                    "pause" -> !isPlayingAfter
                    "play", "resume" -> isPlayingAfter
                    "toggle", "play_pause" -> isPlayingAfter != wasPlaying
                    else -> true
                }
                mapOf(
                    "ok" to true,
                    "action" to normalized,
                    "was_playing" to wasPlaying,
                    "is_playing_after" to isPlayingAfter,
                    "verified" to stateVerified,
                    "reason" to when {
                        !checkState -> "Sent media control: $normalized."
                        stateVerified -> "Sent media control: $normalized (playing: $isPlayingAfter)."
                        else -> "Sent media control: $normalized, but active playback state did not change yet (playing: $isPlayingAfter)."
                    },
                )
            }
        }
    }

    /** Audits a real HTTPS storefront (Fourthwall/Shopify/etc.) without inventing orders, sales, or traffic. */
    fun auditFourthwallStorefront(rawUrl: String): Map<String, Any?> {
        val cleanUrl = rawUrl.trim()
        if (!cleanUrl.startsWith("https://")) {
            return mapOf("ok" to false, "reason" to "Provide an HTTPS storefront URL (e.g. https://grace-of-lord-shop.fourthwall.com).")
        }
        return runCatching {
            val baseUri = Uri.parse(cleanUrl)
            val startMs = System.currentTimeMillis()
            var conn: HttpURLConnection? = null
            val code: Int
            val latencyMs: Int
            val html: String
            try {
                conn = (URL(cleanUrl).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 10_000
                    readTimeout = 10_000
                    instanceFollowRedirects = true
                    setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14) JARVIS-X/1.1")
                }
                code = conn.responseCode
                latencyMs = (System.currentTimeMillis() - startMs).toInt()
                html = if (code in 200..299) {
                    conn.inputStream.bufferedReader().use { it.readText().take(300_000) }
                } else {
                    ""
                }
            } finally {
                runCatching { conn?.disconnect() }
            }
            if (code !in 200..299) {
                return mapOf(
                    "ok" to false,
                    "http_status" to code,
                    "latency_ms" to latencyMs,
                    "reason" to "Storefront returned HTTP $code.",
                )
            }
            val siteTitle = decodeEntities(
                extractMeta(html, "og:title")
                    ?: Regex("<title[^>]*>(.*?)</title>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
                        .find(html)?.groupValues?.getOrNull(1)?.trim()
                    ?: ""
            )
            val metaDesc = decodeEntities(extractMeta(html, "og:description") ?: extractMeta(html, "description") ?: "")
            val ogImage = resolveUrl(baseUri, decodeEntities(extractMeta(html, "og:image") ?: ""))

            val productHrefRegex = Regex("""href=["']((?:https?://[^"']+)?/products?/[^"'?#]+)["']""", RegexOption.IGNORE_CASE)
            val productLinks = LinkedHashSet<String>()
            for (m in productHrefRegex.findAll(html)) {
                val resolved = resolveUrl(baseUri, m.groupValues[1])
                if (resolved.startsWith("https://")) productLinks.add(resolved)
                if (productLinks.size >= 8) break
            }

            val issues = mutableListOf<String>()
            if (siteTitle.isBlank()) issues.add("Missing storefront title / og:title")
            if (metaDesc.isBlank()) issues.add("Missing storefront description / og:description")
            if (ogImage.isBlank()) issues.add("Missing storefront social preview image (og:image)")
            if (productLinks.isEmpty()) issues.add("No /product(s)/ links detected in initial HTML (may be client-rendered)")

            val sampledProducts = mutableListOf<Map<String, Any?>>()
            for (link in productLinks.take(3)) {
                val info = fetchProductFromUrl(link)
                if (info["ok"] == true) {
                    val prodIssues = mutableListOf<String>()
                    if ((info["price"] as? String).isNullOrBlank()) prodIssues.add("missing price")
                    if ((info["description"] as? String).isNullOrBlank()) prodIssues.add("missing description")
                    if ((info["local_image_filename"] as? String).isNullOrBlank()) prodIssues.add("missing downloadable image")
                    sampledProducts.add(
                        mapOf(
                            "url" to link,
                            "title" to info["title"],
                            "price" to info["price"],
                            "currency" to info["currency"],
                            "local_image_filename" to info["local_image_filename"],
                            "issues" to prodIssues,
                        )
                    )
                }
            }

            mapOf(
                "ok" to true,
                "url" to cleanUrl,
                "http_status" to code,
                "latency_ms" to latencyMs,
                "site_title" to siteTitle,
                "product_links_found" to productLinks.size,
                "sampled_products" to sampledProducts,
                "issues" to issues,
                "analytics_note" to "Public storefront inspection only — live orders, revenue, and traffic require authenticated Fourthwall dashboard access.",
                "reason" to "Audited $cleanUrl (HTTP $code, ${latencyMs}ms): ${productLinks.size} product link(s) found, ${sampledProducts.size} sampled, ${issues.size} presentation issue(s).",
            )
        }.getOrElse { err ->
            mapOf("ok" to false, "reason" to "Storefront audit failed: ${err.message ?: "network error"}")
        }
    }

    /**
     * Calls the authenticated Windows PC Companion from native Kotlin so the
     * pairing token remains encrypted inside Android Keystore and never crosses Dart.
     *
     * Matches res/xml/network_security_config.xml: allows https:// everywhere and
     * http:// strictly on loopback hosts (localhost, 127.0.0.1, 10.0.2.2).
     */
    fun performPcRequest(
        baseUrl: String,
        action: String,
        argsJson: String,
        keyStore: SecureKeyStore,
    ): Map<String, Any?> {
        val cleanBase = baseUrl.trim().trimEnd('/')
        if (cleanBase.isEmpty()) {
            return mapOf("ok" to false, "status" to "PC_NOT_CONFIGURED", "reason" to "Set your Windows PC Companion URL in Settings first.")
        }
        val uri = runCatching { Uri.parse(cleanBase) }.getOrNull()
            ?: return mapOf("ok" to false, "reason" to "Invalid PC Companion URL.")
        val scheme = uri.scheme?.lowercase(Locale.ROOT).orEmpty()
        val host = uri.host?.lowercase(Locale.ROOT).orEmpty()
        val isLoopback = host == "127.0.0.1" || host == "localhost" || host == "10.0.2.2"
        if (scheme != "https" && !(scheme == "http" && isLoopback)) {
            return mapOf(
                "ok" to false,
                "status" to "CLEARTEXT_BLOCKED_BY_POLICY",
                "reason" to "Android network policy blocks plain HTTP to $host. Use an https:// tunnel (e.g. Tailscale/Cloudflare) or connect over USB with `adb reverse tcp:8787 tcp:8787` and http://127.0.0.1:8787.",
            )
        }
        val token = keyStore.getApiKeyInternal(SecureKeyStore.SLOT_PC_COMPANION)
        if (token.isNullOrBlank()) {
            return mapOf("ok" to false, "status" to "PC_TOKEN_MISSING", "reason" to "Save your JARVIS_PC_TOKEN in Settings -> Windows PC Companion.")
        }
        return runCatching {
            val payload = JSONObject()
                .put("action", action)
                .put("args", runCatching { JSONObject(argsJson) }.getOrDefault(JSONObject()))
                .toString()
            var conn: HttpURLConnection? = null
            val code: Int
            val raw: String
            try {
                conn = (URL("$cleanBase/command").openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    doOutput = true
                    connectTimeout = 5_000
                    readTimeout = 10_000
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("X-Jarvis-Token", token)
                }
                conn.outputStream.use { it.write(payload.toByteArray(Charsets.UTF_8)) }
                code = conn.responseCode
                raw = (if (code in 200..299) conn.inputStream else conn.errorStream)
                    ?.bufferedReader()?.use { it.readText().take(200_000) }.orEmpty()
            } finally {
                runCatching { conn?.disconnect() }
            }
            if (code == 401) {
                return mapOf("ok" to false, "status" to "PC_UNAUTHORIZED", "reason" to "PC Companion rejected the pairing token (HTTP 401).")
            }
            if (code !in 200..299) {
                return mapOf("ok" to false, "status" to "PC_HTTP_ERROR", "reason" to "PC Companion returned HTTP $code.")
            }
            val parsed = JSONObject(raw)
            jsonToMap(parsed)
        }.getOrElse { err ->
            mapOf("ok" to false, "status" to "PC_UNREACHABLE", "reason" to "Could not reach Windows PC Companion: ${err.message ?: "connection failed"}")
        }
    }

    /** Lists user-uploaded media and downloaded product assets stored inside files/jarvis_workspace. */
    fun listWorkspaceAssets(): List<Map<String, Any?>> {
        val allowedExt = setOf("jpg", "jpeg", "png", "webp", "mp4", "mov", "mkv", "webm")
        return workspaceDir.listFiles()
            .orEmpty()
            .filter { it.isFile && it.extension.lowercase(Locale.ROOT) in allowedExt && it.length() > 0 }
            .sortedByDescending { it.lastModified() }
            .take(40)
            .map { f ->
                val ext = f.extension.lowercase(Locale.ROOT)
                mapOf(
                    "name" to f.name,
                    "path" to f.absolutePath,
                    "kind" to if (ext in setOf("mp4", "mov", "mkv", "webm")) "video" else "image",
                    "size_bytes" to f.length(),
                    "modified_ms" to f.lastModified(),
                    "source" to if (f.name.startsWith("user_")) "user_upload" else "storefront_cache",
                )
            }
    }

    fun deleteWorkspaceAsset(filename: String): Boolean {
        val safeName = File(filename).name
        if (safeName.isBlank() || safeName == "latest_product.json") return false
        val target = File(workspaceDir, safeName)
        return target.exists() && target.delete()
    }

    /** Copies a user-selected document URI from Android's SAF picker safely into jarvis_workspace (zero extra permissions). */
    fun importDocumentUri(uri: Uri): Map<String, Any?> {
        return runCatching {
            val mime = appContext.contentResolver.getType(uri).orEmpty().lowercase(Locale.ROOT)
            val ext = when {
                mime.contains("png") -> "png"
                mime.contains("webp") -> "webp"
                mime.contains("jpeg") || mime.contains("jpg") -> "jpg"
                mime.contains("mp4") -> "mp4"
                mime.contains("quicktime") || mime.contains("mov") -> "mov"
                mime.contains("webm") -> "webm"
                mime.startsWith("video/") -> "mp4"
                else -> "jpg"
            }
            val kind = if (mime.startsWith("video/") || ext in setOf("mp4", "mov", "webm")) "video" else "image"
            val target = File(workspaceDir, "user_${kind}_${System.currentTimeMillis()}.$ext")
            val maxBytes = 50L * 1024L * 1024L
            var total = 0L
            var overflow = false
            val stream = appContext.contentResolver.openInputStream(uri)
                ?: return mapOf("ok" to false, "reason" to "Could not read selected file stream.")
            stream.use { input ->
                target.outputStream().use { output ->
                    val buf = ByteArray(8192)
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        total += n
                        if (total > maxBytes) {
                            overflow = true
                            break
                        }
                        output.write(buf, 0, n)
                    }
                }
            }
            if (overflow || target.length() <= 0) {
                runCatching { target.delete() }
                return mapOf("ok" to false, "reason" to if (overflow) "Selected file exceeds 50 MB workspace limit." else "Selected file was empty.")
            }
            mapOf(
                "ok" to true,
                "name" to target.name,
                "path" to target.absolutePath,
                "kind" to kind,
                "size_bytes" to target.length(),
                "reason" to "Added ${target.name} (${target.length() / 1024} KB) to your media library.",
            )
        }.getOrElse { err ->
            mapOf("ok" to false, "reason" to "Media import failed: ${err.message ?: "unknown error"}")
        }
    }

    /**
     * Stages real product/user media + caption/hashtags to the EXACT requested
     * social platform via ACTION_SEND. Never substitutes Samsung Messages and
     * never claims published (`verified_published` stays false until user confirms).
     */
    fun launchSocialPostWorkflow(
        platform: String,
        caption: String,
        mediaFilename: String?,
    ): Map<String, Any?> {
        val norm = normalizeAppQuery(platform)
        val (displayName, pkg) = when {
            norm.contains("instagram") || Regex("\\b(insta|ig)\\b").containsMatchIn(norm) ->
                "Instagram" to "com.instagram.android"
            norm.contains("youtube") || norm == "yt" ->
                "YouTube" to "com.google.android.youtube"
            norm.contains("facebook") || norm == "fb" ->
                "Facebook" to "com.facebook.katana"
            norm.contains("tiktok") ->
                "TikTok" to "com.zhiliaoapp.musically"
            norm.contains("pinterest") ->
                "Pinterest" to "com.pinterest"
            norm == "x" || norm.contains("twitter") ->
                "X / Twitter" to "com.twitter.android"
            norm.contains("linkedin") ->
                "LinkedIn" to "com.linkedin.android"
            else -> return mapOf(
                "ok" to false,
                "status" to "UNSUPPORTED_PLATFORM",
                "verified_published" to false,
                "reason" to "Unsupported social platform '$platform'. Supported: Instagram, YouTube, Facebook, TikTok, Pinterest, X, LinkedIn.",
            )
        }
        if (!isPackageInstalled(pkg)) {
            return mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "verified_published" to false,
                "reason" to "$displayName ($pkg) is not installed on this phone — refused to substitute another app.",
            )
        }
        if (caption.isNotBlank()) {
            stageClipboard("JARVIS X $displayName Caption", caption.trim())
        }
        val chosenFile = if (!mediaFilename.isNullOrBlank()) {
            File(workspaceDir, File(mediaFilename).name).takeIf { it.exists() && it.length() > 100 }
        } else {
            resolveWorkspaceImage(null)
        }
        val intent = if (chosenFile != null) {
            val isVideo = chosenFile.extension.lowercase(Locale.ROOT) in setOf("mp4", "mov", "mkv", "webm")
            val uri = FileProvider.getUriForFile(appContext, "${appContext.packageName}.fileprovider", chosenFile)
            Intent(Intent.ACTION_SEND).apply {
                type = if (isVideo) "video/*" else "image/*"
                setPackage(pkg)
                putExtra(Intent.EXTRA_STREAM, uri)
                if (caption.isNotBlank()) putExtra(Intent.EXTRA_TEXT, caption.trim())
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        } else {
            Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                setPackage(pkg)
                putExtra(Intent.EXTRA_TEXT, caption.trim())
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        }
        val opened = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        if (!opened) {
            val fallbackLaunch = appContext.packageManager.getLaunchIntentForPackage(pkg)
                ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val fallbackOk = fallbackLaunch != null && runCatching { appContext.startActivity(fallbackLaunch); true }.getOrDefault(false)
            if (!fallbackOk) {
                return mapOf(
                    "ok" to false,
                    "status" to "LAUNCH_FAILED",
                    "verified_published" to false,
                    "reason" to "Could not open $displayName ($pkg). Caption is copied to clipboard.",
                )
            }
        }
        return mapOf(
            "ok" to true,
            "status" to "OPENED_PLATFORM_AWAITING_PUBLISH",
            "platform" to displayName,
            "package" to pkg,
            "used_media_filename" to chosenFile?.name,
            "verified_published" to false,
            "reason" to "Opened $displayName with caption copied to clipboard${if (chosenFile != null) " and media attached (${chosenFile.name})" else ""}. Review and tap Post manually — JARVIS X will not fabricate publication status or metrics.",
        )
    }

    private fun jsonToMap(obj: JSONObject): Map<String, Any?> {
        val out = mutableMapOf<String, Any?>()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            out[k] = jsonValue(obj.opt(k))
        }
        return out
    }

    private fun jsonValue(v: Any?): Any? = when (v) {
        JSONObject.NULL, null -> null
        is JSONObject -> jsonToMap(v)
        is JSONArray -> (0 until v.length()).map { jsonValue(v.opt(it)) }
        else -> v
    }

    private fun stageClipboard(label: String, text: String) {
        val cm = appContext.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
        cm.setPrimaryClip(ClipData.newPlainText(label, text))
    }

    companion object {
        const val DEFAULT_GOOGLE_FLOW_URL = "https://labs.google/fx/tools/flow"
    }
}
