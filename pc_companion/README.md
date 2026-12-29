# JARVIS X — Windows PC Companion

Minimal, stdlib-only authenticated companion service for connecting JARVIS X on Android to your Windows PC.

> **Honest status:** Syntax-, protocol-, and Linux-unit-tested only. Windows execution (`os.startfile`, Windows executables, optional `pywinauto` UI Automation) has **not** been tested on a real Windows PC from this remote Linux VM.

## Supported actions
- `ping` / `capabilities` / `system_status` (OS, disk free space, workspace path, optional `pywinauto` detection)
- `open_url` (`https://` only)
- `open_app` (allowlist: `chrome`, `msedge`, `notepad`, `explorer`, `calc`, `code`, `mspaint`)
- `list_files`, `read_text_file`, `write_text_file`, `summarize_document` (strictly sandboxed inside `JARVIS_PC_WORKSPACE`; path traversal blocked)
- `run_workflow` (up to 10 sequential allowlisted steps with per-step verification)

## Running on Windows
```powershell
$env:JARVIS_PC_TOKEN = "choose-a-strong-random-token"
$env:JARVIS_PC_WORKSPACE = "C:\Users\CHINNU\JARVIS_X_Workspace"
python pc_companion\jarvis_pc_agent.py
```

By default the server binds strictly to `127.0.0.1:8787` (localhost only). To reach it from your Samsung phone, prefer a private VPN/Tailscale tunnel (or HTTPS reverse proxy) rather than exposing port `8787` publicly, and paste the matching URL + token in **JARVIS X -> Settings -> Windows PC Companion** (the token is encrypted inside Android Keystore).
