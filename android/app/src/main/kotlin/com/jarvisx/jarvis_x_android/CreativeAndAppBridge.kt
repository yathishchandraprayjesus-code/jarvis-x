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
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.Locale

/**
 * Handles real device app workflows, Unicode English/Telugu contact lookup,
 * verified WhatsApp messaging, real storefront product extraction, and strict
 * external creative app launches (Canva, Google Flow, CapCut).
 *
 * Guarantees:
 * - Never substitutes an internal generator when Canva, Google Flow, or CapCut is requested.
 * - Reports LAUNCHED_AWAITING_EXPORT / DRAFT_READY instead of faking completion.
 */
class CreativeAndAppBridge(private val context: Context) {

    private val appContext = context.applicationContext

    private val workspaceDir: File
        get() = File(appContext.filesDir, "jarvis_workspace").also { it.mkdirs() }

    fun discoverInstalledApps(): Map<String, Boolean> {
        val packages = mapOf(
            "whatsapp" to "com.whatsapp",
            "whatsapp_business" to "com.whatsapp.w4b",
            "canva" to "com.canva.editor",
            "capcut" to "com.lemon.lvoverseas",
            "chrome" to "com.android.chrome",
            "youtube" to "com.google.android.youtube",
            "instagram" to "com.instagram.android",
            "gmail" to "com.google.android.gm",
            "google_tts" to "com.google.android.tts",
            "samsung_tts" to "com.samsung.SMT",
        )
        return packages.mapValues { (_, pkg) -> isPackageInstalled(pkg) }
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

    fun openApp(appNameOrPackage: String): Map<String, Any?> {
        val key = appNameOrPackage.trim().lowercase(Locale.ROOT)
        val pkg = when {
            key.contains('.') && isPackageInstalled(key) -> key
            key.contains("whatsapp business") -> "com.whatsapp.w4b"
            key.contains("whatsapp") || key.contains("వాట్సాప్") ->
                if (isPackageInstalled("com.whatsapp")) "com.whatsapp" else "com.whatsapp.w4b"
            key.contains("canva") || key.contains("కాన్వా") -> "com.canva.editor"
            key.contains("capcut") || key.contains("క్యాప్") -> "com.lemon.lvoverseas"
            key.contains("chrome") || key.contains("క్రోమ్") -> "com.android.chrome"
            key.contains("youtube") || key.contains("యూట్యూబ్") -> "com.google.android.youtube"
            key.contains("instagram") || key.contains("ఇన్‌స్టా") -> "com.instagram.android"
            key.contains("gmail") || key.contains("mail") -> "com.google.android.gm"
            key.contains("settings") || key.contains("సెట్టింగ్") -> "com.android.settings"
            else -> ""
        }
        if (pkg.isEmpty() || !isPackageInstalled(pkg)) {
            return mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "reason" to "App '$appNameOrPackage' is not installed on this device.",
            )
        }
        val launch = appContext.packageManager.getLaunchIntentForPackage(pkg)
            ?: return mapOf(
                "ok" to false,
                "status" to "LAUNCH_FAILED",
                "reason" to "No launchable screen found for '$appNameOrPackage'.",
            )
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        appContext.startActivity(launch)
        return mapOf(
            "ok" to true,
            "status" to "LAUNCHED_AWAITING_ACTION",
            "package" to pkg,
            "reason" to "Opened $appNameOrPackage. Opening an app is not task completion yet.",
        )
    }

    /** Unicode-aware contact search supporting English and Telugu display names. */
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
        val matches = mutableListOf<Map<String, String>>()
        val uri = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
        val projection = arrayOf(
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.NUMBER,
        )
        val selection = "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} LIKE ?"
        val selectionArgs = arrayOf("%$cleaned%")
        runCatching {
            appContext.contentResolver.query(uri, projection, selection, selectionArgs, null)?.use { c ->
                val seen = mutableSetOf<String>()
                while (c.moveToNext() && matches.size < 8) {
                    val name = c.getString(0)?.trim().orEmpty()
                    val num = c.getString(1)?.replace(Regex("[^0-9+]"), "").orEmpty()
                    val key = "$name|$num"
                    if (num.count { it.isDigit() } >= 7 && seen.add(key)) {
                        matches.add(mapOf("name" to name, "phone" to num))
                    }
                }
            }
        }.onFailure {
            return mapOf("ok" to false, "reason" to "Failed to query contacts: ${it.message}")
        }
        return mapOf(
            "ok" to true,
            "matches" to matches,
            "count" to matches.size,
        )
    }

    fun executeWhatsAppWorkflow(
        contactName: String,
        phoneNumber: String,
        messageBody: String,
        autoSendAuthorized: Boolean,
    ): Map<String, Any?> {
        val body = messageBody.trim()
        val digitsOnly = phoneNumber.filter { it.isDigit() }
        if (digitsOnly.length < 7 || body.isEmpty()) {
            return mapOf(
                "ok" to false,
                "status" to "INVALID_INPUT",
                "reason" to "Resolved phone number (>=7 digits) and non-empty message are required.",
            )
        }
        val waPkg = when {
            isPackageInstalled("com.whatsapp") -> "com.whatsapp"
            isPackageInstalled("com.whatsapp.w4b") -> "com.whatsapp.w4b"
            else -> return mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "reason" to "WhatsApp is not installed on this device.",
            )
        }

        val encoded = URLEncoder.encode(body, "UTF-8")
        val uri = Uri.parse("https://api.whatsapp.com/send?phone=$digitsOnly&text=$encoded")
        val intent = Intent(Intent.ACTION_VIEW, uri).apply {
            setPackage(waPkg)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val started = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        if (!started) {
            return mapOf("ok" to false, "status" to "LAUNCH_FAILED", "reason" to "Could not open WhatsApp chat.")
        }

        if (!autoSendAuthorized) {
            return mapOf(
                "ok" to true,
                "status" to "DRAFT_READY_IN_WHATSAPP",
                "verified_sent" to false,
                "reason" to "Opened WhatsApp chat for \"$contactName\" with your message ready. Review and tap Send (or add as Trusted Contact in Settings for auto-send).",
            )
        }
        if (!JarvisAccessibilityService.isBound()) {
            return mapOf(
                "ok" to true,
                "status" to "DRAFT_READY_NO_ACCESSIBILITY",
                "verified_sent" to false,
                "reason" to "Opened WhatsApp chat for \"$contactName\". Enable Device Control (Accessibility) to verify recipient and send automatically.",
            )
        }
        if (JarvisAccessibilityService.automationPaused) {
            return mapOf(
                "ok" to true,
                "status" to "DRAFT_READY_PAUSED",
                "verified_sent" to false,
                "reason" to "Automation is paused; opened WhatsApp chat for \"$contactName\" without sending.",
            )
        }

        // Wait for WhatsApp chat window to settle and verify header confirms recipient.
        Thread.sleep(1500)
        val inspection = JarvisAccessibilityService.inspectScreen()
        if (inspection["ok"] != true) {
            return mapOf(
                "ok" to true,
                "status" to "DRAFT_READY_UNVERIFIED",
                "verified_sent" to false,
                "reason" to "Opened WhatsApp chat, but could not verify the screen header before sending.",
            )
        }
        @Suppress("UNCHECKED_CAST")
        val elements = inspection["elements"] as? List<Map<String, Any?>> ?: emptyList()
        val expectedToken = contactName.trim().lowercase(Locale.ROOT)
        val headerMatch = expectedToken.isNotEmpty() && elements.any { el ->
            val txt = (el["text"] as? String).orEmpty().lowercase(Locale.ROOT)
            val desc = (el["content_desc"] as? String).orEmpty().lowercase(Locale.ROOT)
            txt.contains(expectedToken) || desc.contains(expectedToken)
        }
        if (!headerMatch) {
            return mapOf(
                "ok" to false,
                "status" to "SAFETY_BLOCKED_HEADER_MISMATCH",
                "verified_sent" to false,
                "reason" to "Safety check blocked sending: WhatsApp conversation header did not confirm recipient \"$contactName\".",
            )
        }
        val clickResult = JarvisAccessibilityService.clickText("Send")
        val sent = clickResult["ok"] == true && clickResult["ui_changed"] == true
        return mapOf(
            "ok" to sent,
            "status" to if (sent) "VERIFIED_SENT" else "SEND_UNVERIFIED",
            "verified_sent" to sent,
            "reason" to if (sent) {
                "Verified WhatsApp message sent to \"$contactName\"."
            } else {
                "Message draft opened for \"$contactName\", but automatic send could not be confirmed."
            },
        )
    }

    /** Launches real Canva app with optional real product image & staged brief. Never substitutes internal generator. */
    fun launchCanvaWorkflow(brief: String, productImageName: String?): Map<String, Any?> {
        if (!isPackageInstalled("com.canva.editor")) {
            return mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "reason" to "Canva is not installed on this device. Install Canva to continue there — JARVIS X will not substitute an internal generator.",
            )
        }
        stageClipboard("JARVIS X Canva Brief", brief)
        val imgFile = productImageName?.takeIf { it.isNotBlank() }?.let { File(workspaceDir, File(it).name) }
        val intent = if (imgFile != null && imgFile.exists()) {
            val uri = FileProvider.getUriForFile(
                appContext,
                "${appContext.packageName}.fileprovider",
                imgFile,
            )
            Intent(Intent.ACTION_SEND).apply {
                type = "image/*"
                setPackage("com.canva.editor")
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_TEXT, brief)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        } else {
            appContext.packageManager.getLaunchIntentForPackage("com.canva.editor")
                ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                ?: return mapOf("ok" to false, "status" to "LAUNCH_FAILED", "reason" to "Could not launch Canva.")
        }
        val started = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        return if (started) {
            mapOf(
                "ok" to true,
                "status" to "OPENED_EXTERNAL_AWAITING_EXPORT",
                "started_at_ms" to System.currentTimeMillis(),
                "used_real_product_image" to (imgFile != null && imgFile.exists()),
                "reason" to "Opened Canva with your brief copied to clipboard${if (imgFile != null && imgFile.exists()) " and real product photo attached" else ""}. Finish and export in Canva, then ask JARVIS X to verify the export.",
            )
        } else {
            mapOf("ok" to false, "status" to "LAUNCH_FAILED", "reason" to "Canva could not be opened on this device.")
        }
    }

    /** Opens Google Flow in Chrome with prompt copied to clipboard. Never substitutes internal video generator. */
    fun launchGoogleFlowWorkflow(prompt: String, customUrl: String?): Map<String, Any?> {
        stageClipboard("JARVIS X Google Flow Prompt", prompt)
        val targetUrl = customUrl?.takeIf { it.startsWith("https://") } ?: DEFAULT_GOOGLE_FLOW_URL
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(targetUrl)).apply {
            if (isPackageInstalled("com.android.chrome")) setPackage("com.android.chrome")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val started = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        return if (started) {
            mapOf(
                "ok" to true,
                "status" to "OPENED_EXTERNAL_AWAITING_EXPORT",
                "started_at_ms" to System.currentTimeMillis(),
                "url" to targetUrl,
                "reason" to "Opened Google Flow in Chrome with your prompt copied to clipboard. Generate & download your clip in Flow, then tap Verify Export.",
            )
        } else {
            mapOf(
                "ok" to false,
                "status" to "LAUNCH_FAILED",
                "reason" to "Prompt copied to clipboard, but Chrome/browser could not be launched cleanly.",
            )
        }
    }

    /** Opens real CapCut app with optional exported video & editing notes. Never renders a replacement video internally. */
    fun launchCapCutWorkflow(brief: String, videoFilename: String?): Map<String, Any?> {
        if (!isPackageInstalled("com.lemon.lvoverseas")) {
            return mapOf(
                "ok" to false,
                "status" to "APP_NOT_INSTALLED",
                "reason" to "CapCut is not installed on this device. Install CapCut to edit there — JARVIS X will not substitute an internal generator.",
            )
        }
        stageClipboard("JARVIS X CapCut Edit Brief", brief)
        val videoFile = videoFilename?.takeIf { it.isNotBlank() }?.let { File(workspaceDir, File(it).name) }
        val intent = if (videoFile != null && videoFile.exists()) {
            val uri = FileProvider.getUriForFile(
                appContext,
                "${appContext.packageName}.fileprovider",
                videoFile,
            )
            Intent(Intent.ACTION_SEND).apply {
                type = "video/*"
                setPackage("com.lemon.lvoverseas")
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        } else {
            appContext.packageManager.getLaunchIntentForPackage("com.lemon.lvoverseas")
                ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                ?: return mapOf("ok" to false, "status" to "LAUNCH_FAILED", "reason" to "Could not launch CapCut.")
        }
        val started = runCatching { appContext.startActivity(intent); true }.getOrDefault(false)
        return if (started) {
            mapOf(
                "ok" to true,
                "status" to "OPENED_EXTERNAL_AWAITING_EXPORT",
                "started_at_ms" to System.currentTimeMillis(),
                "reason" to "Opened CapCut with your editing brief on clipboard. Export your video in CapCut, then ask JARVIS X to verify the export.",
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
                "reason" to "Photos & Videos permission is needed to detect newly exported files.",
            )
        }
        val sinceSec = sinceEpochMs / 1000L
        val found = mutableListOf<Map<String, Any?>>()
        scanMediaUri(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, "video", sinceSec, found)
        scanMediaUri(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "image", sinceSec, found)
        found.sortByDescending { (it["date_added_ms"] as? Long) ?: 0L }
        return mapOf(
            "ok" to true,
            "permission_state" to permState,
            "count" to found.size,
            "exports" to found.take(10),
            "reason" to when {
                found.isNotEmpty() -> "Verified ${found.size} newly exported media file(s)."
                permState == PermissionStateMachine.STATE_PARTIAL_GRANTED ->
                    "No newly exported file visible under partial media access. Grant full access or select the exported file."
                else -> "No newly exported media file detected since workflow started."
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

    /** HTTPS-only storefront fetch extracting real product metadata & saving real product photo locally. */
    fun fetchProductFromUrl(rawUrl: String): Map<String, Any?> {
        val cleanUrl = rawUrl.trim()
        if (!cleanUrl.startsWith("https://")) {
            return mapOf("ok" to false, "reason" to "Please provide an HTTPS storefront/product URL.")
        }
        return runCatching {
            val conn = (URL(cleanUrl).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 10_000
                readTimeout = 10_000
                instanceFollowRedirects = true
                setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14) JARVIS-X/1.1")
            }
            val code = conn.responseCode
            if (code !in 200..299) {
                conn.disconnect()
                return mapOf("ok" to false, "reason" to "Storefront returned HTTP $code.")
            }
            val html = conn.inputStream.bufferedReader().use { it.readText().take(250_000) }
            conn.disconnect()

            var title = extractMeta(html, "og:title")
                ?: Regex("<title[^>]*>(.*?)</title>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
                    .find(html)?.groupValues?.getOrNull(1)?.trim()
                ?: ""
            var imageUrl = extractMeta(html, "og:image") ?: ""
            var price = extractMeta(html, "product:price:amount") ?: ""
            var currency = extractMeta(html, "product:price:currency") ?: ""
            var description = extractMeta(html, "og:description") ?: extractMeta(html, "description") ?: ""

            // Prefer JSON-LD Product block when available.
            val ldMatches = Regex(
                """<script[^>]*type=["']application/ld\+json["'][^>]*>(.*?)</script>""",
                setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL),
            ).findAll(html)
            for (m in ldMatches) {
                val jsonText = m.groupValues[1].trim()
                runCatching {
                    val obj = JSONObject(jsonText)
                    if (obj.optString("@type").contains("Product", ignoreCase = true)) {
                        if (obj.optString("name").isNotBlank()) title = obj.optString("name")
                        if (obj.optString("description").isNotBlank()) description = obj.optString("description")
                        val img = obj.opt("image")
                        if (img is String && img.startsWith("https://")) imageUrl = img
                        val offers = obj.optJSONObject("offers")
                        if (offers != null) {
                            if (offers.optString("price").isNotBlank()) price = offers.optString("price")
                            if (offers.optString("priceCurrency").isNotBlank()) currency = offers.optString("priceCurrency")
                        }
                    }
                }
            }

            if (title.isBlank() && imageUrl.isBlank()) {
                return mapOf("ok" to false, "reason" to "Could not extract real product details from that page.")
            }

            var localImageFilename: String? = null
            if (imageUrl.startsWith("https://")) {
                val imgConn = (URL(imageUrl).openConnection() as HttpURLConnection).apply {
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
                    imgConn.inputStream.use { input ->
                        target.outputStream().use { output -> input.copyTo(output) }
                    }
                    if (target.length() > 100) localImageFilename = target.name
                }
                imgConn.disconnect()
            }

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

    private fun stageClipboard(label: String, text: String) {
        val cm = appContext.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
        cm.setPrimaryClip(ClipData.newPlainText(label, text))
    }

    companion object {
        const val DEFAULT_GOOGLE_FLOW_URL = "https://labs.google/fx/tools/flow"
    }
}
