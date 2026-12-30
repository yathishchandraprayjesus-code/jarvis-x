package com.jarvisx.jarvis_x_android

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Native HTTPS client for Google Gemini generateContent with function calling.
 *
 * Zero manual API-key entry inside the app:
 * 1. Preferred: server-side authenticated backend proxy (`backend/gemini_proxy.py`)
 *    configured once at build time via gitignored `android/developer.properties`
 *    (`JARVIS_AI_BACKEND_URL` + `JARVIS_AI_BACKEND_TOKEN`). GEMINI_API_KEY stays
 *    strictly on the server and never enters the APK, source code, or logs.
 * 2. Backward-compatible fallback: preserves any existing Gemini key already
 *    stored encrypted in Android Keystore (`SecureKeyStore.SLOT_GEMINI`) without
 *    exposing, deleting, or asking the user to re-enter it.
 *
 * Preserves `thinkingConfig.thinkingLevel = "MEDIUM"` on Gemini 3.5 Flash-Lite so
 * multi-step tool calls do not terminate prematurely.
 */
class AiHttpBridge(private val keyStore: SecureKeyStore) {

    fun connectionMode(): String {
        val backendUrl = BuildConfig.AI_BACKEND_URL.trim().trimEnd('/')
        val backendToken = BuildConfig.AI_BACKEND_TOKEN.trim()
        if (backendUrl.isNotEmpty() && backendToken.isNotEmpty() && isAllowedBackendUrl(backendUrl)) {
            return MODE_BACKEND
        }
        if (keyStore.hasApiKey(SecureKeyStore.SLOT_GEMINI)) {
            return MODE_DEVICE_KEYSTORE
        }
        return MODE_UNCONFIGURED
    }

    fun isConfigured(): Boolean = connectionMode() != MODE_UNCONFIGURED

    fun generateWithTools(
        model: String,
        systemInstruction: String,
        contentsJson: String,
        toolsJson: String,
        attachScreenFrame: Boolean,
    ): Map<String, Any?> {
        val mode = connectionMode()
        if (mode == MODE_UNCONFIGURED) {
            return mapOf(
                "ok" to false,
                "error_code" to "AI_NOT_CONFIGURED",
                "error_message" to "AI service is not configured for this build. Direct device controls remain available.",
            )
        }

        val effectiveModel = model.trim().ifEmpty { DEFAULT_MODEL }

        return runCatching {
            val contents = JSONArray(contentsJson)
            if (attachScreenFrame) {
                val frame = JarvisScreenCaptureService.captureFrameBase64Jpeg(70)
                if (frame["ok"] == true) {
                    val b64 = frame["base64"] as String
                    val lastTurn = if (contents.length() > 0) contents.getJSONObject(contents.length() - 1) else null
                    if (lastTurn != null && lastTurn.optString("role") == "user") {
                        val parts = lastTurn.optJSONArray("parts") ?: JSONArray()
                        parts.put(
                            JSONObject().put(
                                "inlineData",
                                JSONObject()
                                    .put("mimeType", "image/jpeg")
                                    .put("data", b64),
                            )
                        )
                        lastTurn.put("parts", parts)
                    }
                }
            }

            val genCfg = JSONObject().put("temperature", 0.35)
            if (effectiveModel.contains("3.5-flash-lite") || effectiveModel.contains("3.1-flash-lite")) {
                genCfg.put("thinkingConfig", JSONObject().put("thinkingLevel", "MEDIUM"))
            }

            val toolsArr = JSONArray(toolsJson)
            val body = JSONObject().apply {
                put(
                    "systemInstruction",
                    JSONObject().put("parts", JSONArray().put(JSONObject().put("text", systemInstruction))),
                )
                put("contents", contents)
                if (toolsArr.length() > 0) {
                    put("tools", JSONArray().put(JSONObject().put("functionDeclarations", toolsArr)))
                }
                put("generationConfig", genCfg)
            }

            if (mode == MODE_BACKEND) {
                val backendUrl = BuildConfig.AI_BACKEND_URL.trim().trimEnd('/')
                val backendToken = BuildConfig.AI_BACKEND_TOKEN.trim()
                val proxyBody = JSONObject(body.toString()).put("model", effectiveModel)
                return postJson(
                    endpoint = "$backendUrl/v1/generate",
                    bodyText = proxyBody.toString(),
                    authHeaderName = "X-Jarvis-App-Token",
                    authHeaderValue = backendToken,
                    effectiveModel = effectiveModel,
                    unwrapProxyEnvelope = true,
                )
            }

            val apiKey = keyStore.getApiKeyInternal(SecureKeyStore.SLOT_GEMINI)
                ?: return mapOf(
                    "ok" to false,
                    "error_code" to "AI_NOT_CONFIGURED",
                    "error_message" to "AI service is not configured for this build. Direct device controls remain available.",
                )
            val endpoint = "https://generativelanguage.googleapis.com/v1beta/models/$effectiveModel:generateContent"
            postJson(
                endpoint = endpoint,
                bodyText = body.toString(),
                authHeaderName = "x-goog-api-key",
                authHeaderValue = apiKey,
                effectiveModel = effectiveModel,
                unwrapProxyEnvelope = false,
            )
        }.getOrElse {
            mapOf(
                "ok" to false,
                "error_code" to "NETWORK_ERROR",
                "error_message" to "Could not reach AI service. Check internet connection.",
            )
        }
    }

    private fun postJson(
        endpoint: String,
        bodyText: String,
        authHeaderName: String,
        authHeaderValue: String,
        effectiveModel: String,
        unwrapProxyEnvelope: Boolean,
    ): Map<String, Any?> {
        val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            doOutput = true
            connectTimeout = 12_000
            readTimeout = 30_000
            setRequestProperty("Content-Type", "application/json; charset=UTF-8")
            setRequestProperty(authHeaderName, authHeaderValue)
        }
        conn.outputStream.use { it.write(bodyText.toByteArray(Charsets.UTF_8)) }

        val status = conn.responseCode
        val stream = if (status in 200..299) conn.inputStream else conn.errorStream
        val raw = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
        conn.disconnect()

        if (status !in 200..299) {
            val friendly = when (status) {
                401, 403 -> "AI service rejected authentication (HTTP $status)."
                429 -> "AI service rate limit or quota reached (HTTP 429). Try again shortly."
                else -> "AI service request failed (HTTP $status)."
            }
            return mapOf(
                "ok" to false,
                "error_code" to "HTTP_$status",
                "error_message" to friendly,
            )
        }

        if (unwrapProxyEnvelope) {
            val envelope = JSONObject(raw)
            if (!envelope.optBoolean("ok", false)) {
                return mapOf(
                    "ok" to false,
                    "error_code" to envelope.optString("error_code", "BACKEND_ERROR"),
                    "error_message" to envelope.optString("error_message", "AI backend returned an error."),
                )
            }
            return mapOf(
                "ok" to true,
                "model" to envelope.optString("model", effectiveModel),
                "raw_json" to envelope.optString("raw_json", "{}"),
            )
        }

        return mapOf(
            "ok" to true,
            "model" to effectiveModel,
            "raw_json" to raw,
        )
    }

    private fun isAllowedBackendUrl(url: String): Boolean {
        val low = url.lowercase()
        return low.startsWith("https://") ||
            low.startsWith("http://127.0.0.1") ||
            low.startsWith("http://localhost")
    }

    companion object {
        const val DEFAULT_MODEL = "gemini-3.5-flash-lite"
        const val MODE_BACKEND = "backend"
        const val MODE_DEVICE_KEYSTORE = "device_keystore"
        const val MODE_UNCONFIGURED = "unconfigured"
    }
}
