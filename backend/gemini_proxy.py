#!/usr/bin/env python3
"""Authenticated server-side proxy for JARVIS X -> Google Gemini API.

Keeps GEMINI_API_KEY strictly on the server (never inside the Android APK,
Dart/Kotlin source code, client logs, or device storage accessible to other apps).

Environment variables:
  GEMINI_API_KEY         Required. Google Gemini API key (stored in Secret Manager / env).
  JARVIS_APP_TOKEN       Required. Shared revocable client auth token for X-Jarvis-App-Token.
  GEMINI_DEFAULT_MODEL   Optional. Defaults to "gemini-3.5-flash-lite".
  PORT                   Optional. Defaults to "8080".
  HOST                   Optional. Defaults to "0.0.0.0" inside container (127.0.0.1 recommended locally).
  GEMINI_UPSTREAM_BASE   Optional. Defaults to "https://generativelanguage.googleapis.com".
"""

from __future__ import annotations

import hmac
import json
import os
import re
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
from typing import Any

DEFAULT_MODEL = "gemini-3.5-flash-lite"
MAX_BODY_BYTES = 6 * 1024 * 1024  # 6 MB cap (supports compressed screen frame attachments).
MODEL_NAME_RE = re.compile(r"^gemini-[a-z0-9._-]+$")


def _load_config() -> dict[str, str]:
    return {
        "api_key": os.environ.get("GEMINI_API_KEY", "").strip(),
        "app_token": os.environ.get("JARVIS_APP_TOKEN", "").strip(),
        "default_model": os.environ.get("GEMINI_DEFAULT_MODEL", DEFAULT_MODEL).strip() or DEFAULT_MODEL,
        "upstream_base": os.environ.get("GEMINI_UPSTREAM_BASE", "https://generativelanguage.googleapis.com")
        .strip()
        .rstrip("/"),
    }


def build_upstream_request(payload: dict[str, Any], default_model: str) -> tuple[str, dict[str, Any]]:
    raw_model = str(payload.get("model", "")).strip() or default_model
    if not MODEL_NAME_RE.match(raw_model):
        raise ValueError(f"Unsupported model name: {raw_model}")

    contents = payload.get("contents")
    if not isinstance(contents, list) or not contents:
        raise ValueError("contents must be a non-empty list.")

    body: dict[str, Any] = {"contents": contents}
    sys_inst = payload.get("systemInstruction")
    if isinstance(sys_inst, dict):
        body["systemInstruction"] = sys_inst

    tools = payload.get("tools")
    if isinstance(tools, list) and tools:
        body["tools"] = tools

    gen_cfg = payload.get("generationConfig")
    if isinstance(gen_cfg, dict):
        effective_cfg = dict(gen_cfg)
    else:
        effective_cfg = {"temperature": 0.35}

    if ("3.5-flash-lite" in raw_model or "3.1-flash-lite" in raw_model) and "thinkingConfig" not in effective_cfg:
        effective_cfg["thinkingConfig"] = {"thinkingLevel": "MEDIUM"}

    body["generationConfig"] = effective_cfg
    return raw_model, body


def forward_to_gemini(payload: dict[str, Any], config: dict[str, str]) -> tuple[int, dict[str, Any]]:
    api_key = config["api_key"]
    if not api_key:
        return 503, {
            "ok": False,
            "error_code": "SERVER_UNCONFIGURED",
            "error_message": "Backend AI service is missing GEMINI_API_KEY configuration.",
        }

    try:
        model, body = build_upstream_request(payload, config["default_model"])
    except ValueError as err:
        return 400, {"ok": False, "error_code": "BAD_REQUEST", "error_message": str(err)}

    url = f"{config['upstream_base']}/v1beta/models/{model}:generateContent"
    raw_body = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=raw_body,
        method="POST",
        headers={
            "Content-Type": "application/json; charset=UTF-8",
            "x-goog-api-key": api_key,
        },
    )

    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            status = resp.status
            text = resp.read().decode("utf-8", errors="replace")
            return status, {"ok": True, "model": model, "raw_json": text}
    except urllib.error.HTTPError as http_err:
        status = http_err.code
        friendly = (
            f"Upstream AI service rejected the request (HTTP {status})."
            if status in (401, 403)
            else f"Upstream AI service rate limit reached (HTTP 429)."
            if status == 429
            else f"Upstream AI service failed (HTTP {status})."
        )
        return status, {
            "ok": False,
            "error_code": f"HTTP_{status}",
            "error_message": friendly,
        }
    except Exception:
        # Never leak raw URLs, headers, or credentials in error responses.
        return 502, {
            "ok": False,
            "error_code": "UPSTREAM_ERROR",
            "error_message": "Could not reach upstream AI service.",
        }


def build_handler(config_provider=_load_config) -> type[BaseHTTPRequestHandler]:
    class ProxyHandler(BaseHTTPRequestHandler):
        def _send(self, code: int, payload: dict[str, Any]) -> None:
            raw = json.dumps(payload).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(raw)

        def do_GET(self) -> None:  # noqa: N802
            if self.path != "/health":
                self._send(404, {"ok": False, "error_code": "NOT_FOUND"})
                return
            cfg = config_provider()
            self._send(
                200,
                {
                    "ok": True,
                    "configured": bool(cfg["api_key"] and cfg["app_token"]),
                    "default_model": cfg["default_model"],
                },
            )

        def do_POST(self) -> None:  # noqa: N802
            if self.path != "/v1/generate":
                self._send(404, {"ok": False, "error_code": "NOT_FOUND"})
                return
            cfg = config_provider()
            expected = cfg["app_token"]
            provided = self.headers.get("X-Jarvis-App-Token", "")
            if not expected or not hmac.compare_digest(provided, expected):
                self._send(401, {"ok": False, "error_code": "UNAUTHORIZED", "error_message": "Unauthorized client."})
                return

            raw_len = self.headers.get("Content-Length", "0")
            try:
                length = int(raw_len)
            except ValueError:
                self._send(400, {"ok": False, "error_code": "BAD_LENGTH"})
                return
            if length <= 0 or length > MAX_BODY_BYTES:
                self._send(413, {"ok": False, "error_code": "PAYLOAD_TOO_LARGE"})
                return

            try:
                payload = json.loads(self.rfile.read(length).decode("utf-8"))
            except Exception:
                self._send(400, {"ok": False, "error_code": "INVALID_JSON"})
                return
            if not isinstance(payload, dict):
                self._send(400, {"ok": False, "error_code": "INVALID_JSON"})
                return

            status, result = forward_to_gemini(payload, cfg)
            self._send(status, result)

        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            # Suppress request logging so prompt data or headers are never written to logs.
            return

    return ProxyHandler


def main() -> None:
    cfg = _load_config()
    host = os.environ.get("HOST", "127.0.0.1")
    port = int(os.environ.get("PORT", "8080"))
    if not cfg["api_key"]:
        print("WARNING: GEMINI_API_KEY is not set; /v1/generate will return 503.")
    if not cfg["app_token"]:
        print("WARNING: JARVIS_APP_TOKEN is not set; all /v1/generate requests will be rejected (401).")
    print(f"JARVIS X Gemini Proxy listening on http://{host}:{port} (model: {cfg['default_model']})")
    HTTPServer((host, port), build_handler()).serve_forever()


if __name__ == "__main__":
    main()
