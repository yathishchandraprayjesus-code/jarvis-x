package com.jarvisx.jarvis_x_android

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Native HTTPS client for Google Gemini generateContent with function calling.
 *
 * Security & reliability choices:
 * - Reads the decrypted BYO API key directly from SecureKeyStore so the key
 *   never enters the Dart isolate or UI layer.
 * - Uses thinkingConfig.thinkingLevel = "MEDIUM" on Gemini 3.5 Flash-Lite so
 *   multi-step tool calls do not terminate prematurely (per Google API docs).
 */
class AiHttpBridge(private val keyStore: SecureKeyStore) {

    fun generateWithTools(
        model: String,
        systemInstruction: String,
        contentsJson: String,
        toolsJson: String,
        attachScreenFrame: Boolean,
    ): Map<String, Any?> {
        val apiKey = keyStore.getApiKeyInternal(SecureKeyStore.SLOT_GEMINI)
            ?: return mapOf(
                "ok" to false,
                "error_code" to "NO_API_KEY",
                "error_message" to "No Gemini API key configured. Add your key in Settings to enable full English & Telugu reasoning.",
            )

        val effectiveModel = model.trim().ifEmpty { DEFAULT_MODEL }
        val endpoint = "https://generativelanguage.googleapis.com/v1beta/models/$effectiveModel:generateContent"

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

            val body = JSONObject().apply {
                put(
                    "systemInstruction",
                    JSONObject().put("parts", JSONArray().put(JSONObject().put("text", systemInstruction))),
                )
                put("contents", contents)
                val toolsArr = JSONArray(toolsJson)
                if (toolsArr.length() > 0) {
                    put("tools", JSONArray().put(JSONObject().put("functionDeclarations", toolsArr)))
                }
                val genCfg = JSONObject().put("temperature", 0.35)
                if (effectiveModel.contains("3.5-flash-lite") || effectiveModel.contains("3.1-flash-lite")) {
                    genCfg.put("thinkingConfig", JSONObject().put("thinkingLevel", "MEDIUM"))
                }
                put("generationConfig", genCfg)
            }

            val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                doOutput = true
                connectTimeout = 12_000
                readTimeout = 30_000
                setRequestProperty("Content-Type", "application/json; charset=UTF-8")
                setRequestProperty("x-goog-api-key", apiKey)
            }
            conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }

            val status = conn.responseCode
            val stream = if (status in 200..299) conn.inputStream else conn.errorStream
            val raw = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            conn.disconnect()

            if (status !in 200..299) {
                val friendly = when (status) {
                    401, 403 -> "Gemini API key was rejected (HTTP $status). Update your key in Settings."
                    429 -> "Gemini API rate limit or quota reached (HTTP 429). Try again shortly."
                    else -> "Gemini API request failed (HTTP $status)."
                }
                return mapOf(
                    "ok" to false,
                    "error_code" to "HTTP_$status",
                    "error_message" to friendly,
                )
            }
            mapOf(
                "ok" to true,
                "model" to effectiveModel,
                "raw_json" to raw,
            )
        }.getOrElse { err ->
            mapOf(
                "ok" to false,
                "error_code" to "NETWORK_ERROR",
                "error_message" to "Could not reach Gemini API: ${err.message ?: "check internet connection"}",
            )
        }
    }

    companion object {
        const val DEFAULT_MODEL = "gemini-3.5-flash-lite"
    }
}
