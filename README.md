# JARVIS X (Redesigned Architecture)

Clean rebuilt Flutter + Kotlin Android assistant (`com.jarvisx.jarvis_x_android`, `version: 1.1.0+30`) designed around reliability, minimal Muse-inspired UX, English & Telugu understanding, verified device automation, and strict external creative-tool fidelity.

> [!IMPORTANT]
> **Signing & in-place data preservation:** This project preserves the exact package ID (`com.jarvisx.jarvis_x_android`), the exact 14-table SQLite database (`jarvis_x_standalone.db` + 5 migrated columns), and the Android Keystore alias (`jarvis_x_master_aes_key`).
> To upgrade in place over release build 29 without wiping existing data, sign locally using `android/key.properties` (gitignored — never commit keystores!) matching certificate SHA-256 `792210a2...628a`.

## Key Architecture Fixes

- **One clean conversational UI** (`lib/ui/home_screen.dart`): replaces 8 fragmented technical screens with a single Muse-inspired home screen, lightweight RMS-reactive `VoiceOrb`, collapsible live task strip, `TasksSheet`, and compact `SettingsSheet`.
- **Voice, Audio Focus & TTS** (`VoiceController.kt` + `JarvisMicService.kt`):
  - Separated `foregroundServiceType="microphone"` from background jobs (`JobScheduler`).
  - Proper Android `AudioFocus` around both STT and TTS, plus 180ms echo-tail delay for clean barge-in.
  - Excludes our own package when choosing `RecognitionService`.
  - Reports actual Telugu (`te-IN`) / English (`en-IN`) TTS voice-pack availability honestly.
- **Real-time Screen Vision** (`JarvisScreenCaptureService.kt`): Android 14 single-use `MediaProjection` consent, `Callback.onStop()` cleanup, Samsung row-stride-safe bitmap decoding, and automatic blocking on sensitive windows.
- **Verified Accessibility Automation** (`JarvisAccessibilityService.kt`): subscribes to click/text-change/focus/scroll/window events, supports paste fallback for typing and swipe fallback for scrolling, checks `screenSignature` before/after every action, and blocks passwords/OTP/wallets.
- **Android 14 / One UI 6 Permission State Machine** (`PermissionStateMachine.kt`): distinguishes `PARTIAL_GRANTED` (`READ_MEDIA_VISUAL_USER_SELECTED`), `ENABLED_NOT_BOUND` (Accessibility toggle ON but waiting for OS rebind), `PERMANENTLY_DENIED`, and `SESSION_CONSENT_REQUIRED` (`MediaProjection`) — stops repeated nagging loops.
- **Central Orchestrator & Multitasking** (`lib/core/orchestrator.dart`, `lib/core/resource_scheduler.dart`):
  - Multi-turn Gemini function calling (`gemini-3.5-flash-lite` with `thinkingLevel=MEDIUM`), supporting English, Telugu (`తెలుగు`), and Tenglish without ASCII-only regex hijacking.
  - API keys remain strictly inside Android Keystore + native Kotlin `AiHttpBridge` — **never** returned to Dart/UI.
  - Concurrent non-UI tasks with explicit exclusive locks (`SCREEN`, `MIC`, `AUDIO`), cooperative `pause()` / `resume()` / `cancel()`, and SQLite checkpoints.
- **Strict Creative Tool Fidelity** (`CreativeAndAppBridge.kt`, `lib/core/tool_registry.dart`): Canva, Google Flow, and CapCut requests launch **only** those real apps/URLs with real product data/photo staging and `MediaStore` export verification — never substituting an internal generator.
- **Zero External Paid Services / Zero Bloat**: uses only Flutter SDK (`material_ui`) + native Android APIs (no third-party pub bloat, no Muse scraping/paid API).

## Project Verification Commands

```bash
flutter analyze
flutter test
cd android && ./gradlew :app:compileDebugKotlin
```

> Release APK builds are intentionally held until real-device verification passes on Samsung Android 14 (One UI 6). See [docs/SAMSUNG_ONE_UI_6_VERIFICATION.md](docs/SAMSUNG_ONE_UI_6_VERIFICATION.md).

## Local Release Signing (Keep Out of Git)

Create `android/key.properties` locally when ready to produce a signed release build:

```properties
storeFile=/absolute/path/to/your/existing-release.keystore
storePassword=...
keyAlias=...
keyPassword=...
```
