# Samsung Android 14 (One UI 6) Real-Device Verification Checklist

Because this rebuild was created and verified on a remote Linux VM without an attached Samsung phone, complete every check below on your physical Samsung device before cutting a signed release APK.

## 0. Build & Install Check (Local Machine with USB ADB)
- [ ] Verify local keystore SHA-256 matches `792210a2800a9d0e2c22a0e23e7cad435ae66b2e2bd9cb8d92b8362695cf628a` before upgrading over build 29.
- [ ] Confirm existing SQLite data (`jarvis_x_standalone.db`: conversations, memories, tasks, settings) stays intact after install.
- [ ] Confirm One UI 6 edge-to-edge layout: status bar, gesture bar, and Samsung keyboard do not cover header pills or input bar.

## 1. Voice & Microphone (`VoiceController.kt`)
- [ ] First mic tap asks for `RECORD_AUDIO` once and starts listening cleanly.
- [ ] Live partial transcription updates above the input bar while speaking.
- [ ] Barge-in test: tap Voice Orb while JARVIS X is speaking — TTS stops immediately, mic waits ~180ms and does **not** capture its own voice.
- [ ] Test during an active phone/WhatsApp call — reports mic busy cleanly instead of hanging.
- [ ] Switch language to `తెలుగు (te-IN)` in Settings: confirm voice recognition and check Telugu TTS status (`Ready` vs missing Google Speech Services voice pack).

## 2. Spoken Responses & Conversation
- [ ] Spoken reply plays smoothly without cutting off mid-sentence and ducks background media cleanly.
- [ ] Turn off "Speak replies after voice commands" — replies stay silent.
- [ ] Predictive back gesture while listening cancels listening instead of closing the app abruptly.

## 3. Screen Vision (`JarvisScreenCaptureService.kt`)
- [ ] Tap `Vision` pill — Android 14 consent dialog appears **once** (no background re-prompt loops).
- [ ] Lock the phone and unlock — pill flips cleanly back to `Vision` (Off) via `MediaProjection.Callback.onStop()`.
- [ ] Open a password field / banking app / OTP screen — capture refuses with sensitive-screen notice.
- [ ] Verify Samsung GPU screenshots have no green/skewed row-stride distortion.

## 4. Accessibility & Real Automation (`JarvisAccessibilityService.kt`)
- [ ] On sideloaded install: follow *App Info -> ⋮ -> Allow restricted settings*, then enable JARVIS X in Accessibility.
- [ ] If Android shows `Re-toggle` (`ENABLED_NOT_BOUND`), toggle Accessibility off/on once and confirm Settings updates to `Active` on app resume.
- [ ] Ask JARVIS X to inspect a screen, tap a button, type text, and scroll — confirm `Verified tap` / `Verified text` badges only appear when the screen actually updated.

## 5. WhatsApp & Creative Workflows
- [ ] Non-trusted contact (English and Telugu contact names): confirms an inline **Approve / Cancel** card appears before sending.
- [ ] Trusted contact (configured in Settings): opens chat, verifies header name matches recipient, taps Send, and reports `Verified sent` (or `Draft ready` if header doesn't match).
- [ ] Request a **Canva** poster with a storefront URL — confirms real product info/photo downloaded and real Canva opens (never internal generator). If Canva is uninstalled, confirms honest unavailable message.
- [ ] Request a **Google Flow** video — Chrome opens `labs.google/fx/tools/flow` with prompt staged on clipboard.
- [ ] Request **CapCut** editing — real CapCut opens with brief staged on clipboard.
- [ ] Export a file in Canva/CapCut/Flow, tap **Verify Export** — confirms new file detected under both full and partial media permissions.

## 6. Permissions & Battery (One UI 6 Specific)
- [ ] Choose "Select photos and videos" (partial access) — Settings shows `Partial`, does **not** nag on every open.
- [ ] Deny Microphone twice — Settings shows `Open Settings` instead of looping OS permission dialogs.
- [ ] Check One UI 6 *Device care -> Battery -> Background usage limits* — confirm JARVIS X is Unrestricted / Never sleeping.

## 7. Multitasking & Security
- [ ] Run two independent tasks concurrently (e.g., product fetch + external workflow waiting) — verify Tasks sheet shows live progress, pause, resume, and cancel.
- [ ] Confirm Settings has **no** Gemini API-key input field and shows only read-only **AI Service** status (`Connected automatically (gemini-3.5-flash-lite)` or `Direct device mode`).

## 8. Phone-Native AI-to-AI, GRACE OF LORD & Voice Call Mode
- [ ] Open Settings -> **Connected AI & Creative Apps**: verify discovered status for Muse, ChatGPT, Claude, Perplexity, Copilot, Gemini, Canva, CapCut, Adobe Express, and Google Flow matches apps actually installed.
- [ ] Test `send_prompt_to_ai_app` (with Accessibility bound) against a real installed AI app (e.g. ChatGPT / Claude / Muse): verify JARVIS enters the prompt, submits it, captures **only** the real response text shown on screen, and stops cleanly with `Sign-in required` on login/CAPTCHA/payment screens.
- [ ] Open the Storefront icon (**GRACE OF LORD** Business sheet), save your real HTTPS Fourthwall URL, and tap **Save & Audit**: confirm real sampled product data & presentation issues appear (never invented orders/sales/traffic).
- [ ] Tap **Run Marketing** (and **+ Video Flow**): confirm Tasks -> **Workflows** displays the persisted multi-step stages (`Planning` -> `Delegating` -> `Working` -> `Reviewing`) and does **not** falsely report `Completed` while Canva/Flow exports or Muse sign-in remain pending.
- [ ] Request an **Adobe Express** banner — verify real Adobe Express opens with brief/photo (or reports unavailable honestly when uninstalled).
- [ ] Test `Call <contact>` (English/Telugu): confirm Android dialer opens via `ACTION_DIAL` (never auto-places calls without your tap).
- [ ] Test media controls (`pause music`, `resume music`, `next song`, `volume up`, `volume down`) while YouTube Music or Spotify plays.
- [ ] Test continuous **Voice Call mode** (phone icon next to input bar): confirm mic auto-rearms ~260ms after TTS ends and saying `"stop"` / `"bye"` / `"end call"` / `"ఆపు"` exits cleanly.
- [ ] Approve or cancel a WhatsApp card, force-close and reopen JARVIS X — confirm the resolved approval ID remains locked and cannot double-send.

## 9. Windows PC Companion (Separate Windows Test)
- [ ] Run `pc_companion/jarvis_pc_agent.py` on Windows with `JARVIS_PC_TOKEN` set, verify authenticated `127.0.0.1:8787` requests (`ping`, `capabilities`, `open_url`, `open_app`) work, and test optional `pywinauto` UI actions if needed.

