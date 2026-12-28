#!/usr/bin/env python3
"""Minimal authenticated Windows PC Companion prototype for JARVIS X.

Status: Syntax- and protocol-tested on Linux only. Windows UI Automation
(opening apps, typing, screen capture via pywinauto/UIAutomation) is NOT
executed or verified until run on the user's Windows PC.

Zero third-party dependencies required for the pairing/status server.
"""

from __future__ import annotations

import hmac
import json
import os
import platform
import secrets
import shutil
import subprocess
from http.server import BaseHTTPRequestHandler, HTTPServer
from typing import Any


def discover_capabilities() -> dict[str, Any]:
    return {
        "os": platform.system(),
        "release": platform.release(),
        "python": platform.python_version(),
        "supported_actions": ["ping", "capabilities", "open_url", "open_app"],
        "ui_automation_available": False,
        "ui_automation_note": "Install optional pywinauto on Windows to enable verified UI actions.",
    }


def execute_command(action: str, args: dict[str, Any]) -> dict[str, Any]:
    if action == "ping":
        return {"ok": True, "status": "ONLINE"}
    if action == "capabilities":
        return {"ok": True, "capabilities": discover_capabilities()}
    if action == "open_url":
        url = str(args.get("url", "")).strip()
        if not url.startswith("https://"):
            return {"ok": False, "reason": "Only https:// URLs are allowed."}
        if platform.system() == "Windows":
            os.startfile(url)  # type: ignore[attr-defined]
            return {"ok": True, "status": "OPENED_URL", "url": url}
        return {"ok": False, "status": "UNSUPPORTED_OS", "reason": "open_url requires Windows host."}
    if action == "open_app":
        app = str(args.get("app", "")).strip()
        allowed = {"chrome", "notepad", "explorer", "calc"}
        if app.lower() not in allowed:
            return {"ok": False, "reason": f"App '{app}' is not in the allowlist {sorted(allowed)}."}
        if platform.system() == "Windows" and shutil.which(app):
            subprocess.Popen([app])
            return {"ok": True, "status": "LAUNCHED", "app": app}
        return {"ok": False, "status": "UNAVAILABLE", "reason": f"'{app}' unavailable on {platform.system()}."}
    return {"ok": False, "reason": f"Unsupported action: {action}"}


def build_handler(token: str) -> type[BaseHTTPRequestHandler]:
    class Handler(BaseHTTPRequestHandler):
        def _send(self, code: int, payload: dict[str, Any]) -> None:
            raw = json.dumps(payload).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def do_POST(self) -> None:  # noqa: N802
            provided = self.headers.get("X-Jarvis-Token", "")
            if not hmac.compare_digest(provided, token):
                self._send(401, {"ok": False, "reason": "Unauthorized"})
                return
            length = int(self.headers.get("Content-Length", "0"))
            try:
                body = json.loads(self.rfile.read(length).decode("utf-8"))
            except Exception:
                self._send(400, {"ok": False, "reason": "Invalid JSON"})
                return
            action = str(body.get("action", ""))
            args = body.get("args", {})
            if not isinstance(args, dict):
                self._send(400, {"ok": False, "reason": "args must be an object"})
                return
            self._send(200, execute_command(action, args))

        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            return

    return Handler


def main() -> None:
    token = os.environ.get("JARVIS_PC_TOKEN") or secrets.token_urlsafe(24)
    host = "127.0.0.1"
    port = int(os.environ.get("JARVIS_PC_PORT", "8787"))
    print(f"JARVIS X PC Companion listening on http://{host}:{port} (localhost only)")
    if not os.environ.get("JARVIS_PC_TOKEN"):
        print("Tip: set JARVIS_PC_TOKEN in your environment to reuse a persistent pairing token.")
    server = HTTPServer((host, port), build_handler(token))
    server.serve_forever()


if __name__ == "__main__":
    main()
