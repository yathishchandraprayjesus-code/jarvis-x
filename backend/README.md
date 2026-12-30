# JARVIS X — Secure Gemini Backend Proxy

Keeps `GEMINI_API_KEY` strictly on the server so users never paste an API key inside the Android app and no Gemini key is ever bundled into the APK or source code.

## Security model
- `GEMINI_API_KEY` lives **only** in server environment / Secret Manager.
- Client requests authenticate via `X-Jarvis-App-Token` (`hmac.compare_digest` constant-time check).
- Request bodies and headers are **never logged**.
- `thinkingConfig.thinkingLevel = "MEDIUM"` is preserved for `gemini-3.5-flash-lite` and `gemini-3.1-flash-lite`.
- On Android, `AiHttpBridge.kt` uses:
  1. **Backend proxy** (`BuildConfig.AI_BACKEND_URL` + `BuildConfig.AI_BACKEND_TOKEN`) when configured once by the developer in gitignored `android/developer.properties`.
  2. **Existing encrypted Android Keystore key** (`SecureKeyStore.SLOT_GEMINI`) if already provisioned on an upgraded device — preserving the working connection without asking the user again or exposing/deleting the key.

## One-time developer configuration (outside the app UI)

1. Run the proxy on an HTTPS host (e.g. Google Cloud Run with Secret Manager):
   - Set `GEMINI_API_KEY` (secret)
   - Set `JARVIS_APP_TOKEN` (random revocable client token, e.g. `python -c "import secrets; print(secrets.token_urlsafe(32))"`)
2. Create gitignored `android/developer.properties` locally before building (never commit it):
   ```properties
   JARVIS_AI_BACKEND_URL=https://your-proxy-host.example
   JARVIS_AI_BACKEND_TOKEN=your-revocable-client-token
   ```
   > Gradle explicitly **fails the build** if `GEMINI_API_KEY` or an `AIza...` Gemini key is placed in `developer.properties`.

## Local check (no real key needed)
```bash
python3 -m py_compile backend/gemini_proxy.py
```
For production multi-user distribution, pair this proxy with per-user Firebase Auth / Play Integrity App Check tokens instead of a single shared client token.
