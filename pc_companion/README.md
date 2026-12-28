# JARVIS X Windows PC Companion (Prototype)

Minimal localhost-only companion protocol (`127.0.0.1:8787`, zero third-party dependencies) authenticated via `X-Jarvis-Token` (`JARVIS_PC_TOKEN`).

> **Verification status:** Syntax- and handler-checked on Linux only. Windows execution (`os.startfile`, allowlisted app launch, and future `pywinauto` UI Automation) has **not** been tested on a physical Windows PC yet.
>
> Never expose port `8787` publicly without TLS and strong authentication.
