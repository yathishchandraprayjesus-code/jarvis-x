#!/usr/bin/env python3
"""Minimal authenticated Windows PC Companion prototype for JARVIS X.

Status: Syntax- and protocol-tested on Linux only. Windows UI Automation
(opening apps, typing, screen capture via pywinauto/UIAutomation) is NOT
executed or verified until run on the user's Windows PC.

Zero third-party dependencies required for the pairing/status server.
"""

from __future__ import annotations

import argparse
import hmac
import json
import os
import platform
import secrets
import shutil
import subprocess
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from typing import Any

MAX_READ_BYTES = 128_000
MAX_WRITE_BYTES = 256_000
ALLOWED_APPS = {"chrome", "msedge", "notepad", "explorer", "calc", "code", "mspaint"}
ALLOWED_TEXT_EXTS = {".txt", ".md", ".csv", ".json", ".html", ".xml", ".log"}


def get_workspace_dir() -> Path:
    raw = os.environ.get("JARVIS_PC_WORKSPACE") or str(Path.home() / "JARVIS_X_Workspace")
    path = Path(raw).expanduser().resolve()
    path.mkdir(parents=True, exist_ok=True)
    return path


def _safe_workspace_path(rel_path: str) -> Path:
    workspace = get_workspace_dir()
    cleaned = rel_path.strip().lstrip("/\\")
    if not cleaned:
        return workspace
    candidate = (workspace / cleaned).resolve()
    try:
        candidate.relative_to(workspace)
    except ValueError as exc:
        raise ValueError("Path escapes JARVIS_PC_WORKSPACE.") from exc
    return candidate


def _detect_pywinauto() -> bool:
    if platform.system() != "Windows":
        return False
    try:
        import importlib.util

        return importlib.util.find_spec("pywinauto") is not None
    except Exception:
        return False


def discover_capabilities() -> dict[str, Any]:
    has_pywinauto = _detect_pywinauto()
    return {
        "os": platform.system(),
        "release": platform.release(),
        "python": platform.python_version(),
        "workspace": str(get_workspace_dir()),
        "supported_actions": [
            "ping",
            "capabilities",
            "system_status",
            "open_url",
            "open_app",
            "list_files",
            "read_text_file",
            "write_text_file",
            "summarize_document",
            "run_workflow",
            "stage_antigravity_task",
            "read_antigravity_result",
        ],
        "allowed_apps": sorted(ALLOWED_APPS),
        "ui_automation_available": has_pywinauto,
        "ui_automation_note": (
            "pywinauto detected for optional verified UI control."
            if has_pywinauto
            else "Install optional pywinauto on Windows to enable verified UI actions."
        ),
    }


def _summarize_text(text: str, name: str) -> dict[str, Any]:
    lines = text.splitlines()
    words = [w for w in text.split() if w.strip()]
    headings = [ln.strip() for ln in lines if ln.strip().startswith("#")][:10]
    return {
        "file": name,
        "line_count": len(lines),
        "word_count": len(words),
        "char_count": len(text),
        "headings": headings,
        "preview": text[:600],
    }


def execute_command(action: str, args: dict[str, Any]) -> dict[str, Any]:
    if action == "ping":
        return {"ok": True, "status": "ONLINE"}
    if action == "capabilities":
        return {"ok": True, "capabilities": discover_capabilities()}
    if action == "system_status":
        ws = get_workspace_dir()
        usage = shutil.disk_usage(ws)
        return {
            "ok": True,
            "os": platform.system(),
            "release": platform.release(),
            "python": platform.python_version(),
            "workspace": str(ws),
            "disk_free_gb": round(usage.free / (1024**3), 2),
            "disk_total_gb": round(usage.total / (1024**3), 2),
            "ui_automation_available": _detect_pywinauto(),
        }
    if action == "open_url":
        url = str(args.get("url", "")).strip()
        if not url.startswith("https://"):
            return {"ok": False, "reason": "Only https:// URLs are allowed."}
        if platform.system() == "Windows":
            os.startfile(url)  # type: ignore[attr-defined]
            return {"ok": True, "status": "OPENED_URL", "url": url}
        return {"ok": False, "status": "UNSUPPORTED_OS", "reason": "open_url requires Windows host."}
    if action == "open_app":
        app = str(args.get("app", "")).strip().lower()
        if app not in ALLOWED_APPS:
            return {"ok": False, "reason": f"App '{app}' is not in the allowlist {sorted(ALLOWED_APPS)}."}
        if platform.system() == "Windows" and shutil.which(app):
            subprocess.Popen([app])
            return {"ok": True, "status": "LAUNCHED", "app": app}
        return {"ok": False, "status": "UNAVAILABLE", "reason": f"'{app}' unavailable on {platform.system()}."}
    if action == "list_files":
        rel = str(args.get("path", "")).strip()
        try:
            target = _safe_workspace_path(rel)
        except ValueError as err:
            return {"ok": False, "reason": str(err)}
        if not target.exists() or not target.is_dir():
            return {"ok": False, "reason": "Directory does not exist inside JARVIS_PC_WORKSPACE."}
        ws = get_workspace_dir()
        entries = []
        for item in sorted(target.iterdir(), key=lambda p: p.name.lower())[:100]:
            entries.append(
                {
                    "name": item.name,
                    "path": str(item.relative_to(ws)).replace("\\", "/"),
                    "is_dir": item.is_dir(),
                    "size_bytes": item.stat().st_size if item.is_file() else 0,
                }
            )
        return {"ok": True, "workspace": str(ws), "entries": entries, "count": len(entries)}
    if action == "read_text_file":
        rel = str(args.get("path", "")).strip()
        if not rel:
            return {"ok": False, "reason": "path is required."}
        try:
            target = _safe_workspace_path(rel)
        except ValueError as err:
            return {"ok": False, "reason": str(err)}
        if not target.exists() or not target.is_file():
            return {"ok": False, "reason": "File not found in JARVIS_PC_WORKSPACE."}
        if target.suffix.lower() not in ALLOWED_TEXT_EXTS:
            return {"ok": False, "reason": f"Extension '{target.suffix}' is not in allowed text formats."}
        data = target.read_bytes()[:MAX_READ_BYTES]
        text = data.decode("utf-8", errors="replace")
        return {"ok": True, "path": rel, "truncated": target.stat().st_size > MAX_READ_BYTES, "content": text}
    if action == "write_text_file":
        rel = str(args.get("path", "")).strip()
        content = str(args.get("content", ""))
        if not rel:
            return {"ok": False, "reason": "path is required."}
        encoded = content.encode("utf-8")
        if len(encoded) > MAX_WRITE_BYTES:
            return {"ok": False, "reason": f"Content exceeds {MAX_WRITE_BYTES} bytes limit."}
        try:
            target = _safe_workspace_path(rel)
        except ValueError as err:
            return {"ok": False, "reason": str(err)}
        if target.suffix.lower() not in ALLOWED_TEXT_EXTS:
            return {"ok": False, "reason": f"Extension '{target.suffix}' is not in allowed text formats."}
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(encoded)
        return {"ok": True, "path": rel, "bytes_written": len(encoded), "verified": target.exists()}
    if action == "summarize_document":
        rel = str(args.get("path", "")).strip()
        read_res = execute_command("read_text_file", {"path": rel})
        if not read_res.get("ok"):
            return read_res
        summary = _summarize_text(str(read_res["content"]), rel)
        summary["ok"] = True
        return summary
    if action == "run_workflow":
        steps = args.get("steps", [])
        if not isinstance(steps, list) or not steps:
            return {"ok": False, "reason": "steps must be a non-empty list of {action, args}."}
        if len(steps) > 10:
            return {"ok": False, "reason": "Maximum 10 steps per workflow."}
        results = []
        ok_count = 0
        for idx, step in enumerate(steps):
            if not isinstance(step, dict):
                results.append({"index": idx, "ok": False, "reason": "Invalid step object."})
                continue
            step_action = str(step.get("action", ""))
            if step_action == "run_workflow":
                results.append({"index": idx, "ok": False, "reason": "Nested workflows are disallowed."})
                continue
            step_args = step.get("args", {})
            if not isinstance(step_args, dict):
                results.append({"index": idx, "ok": False, "reason": "args must be an object."})
                continue
            out = execute_command(step_action, step_args)
            if out.get("ok"):
                ok_count += 1
            results.append({"index": idx, "action": step_action, **out})
        return {
            "ok": ok_count == len(steps),
            "completed_steps": ok_count,
            "total_steps": len(steps),
            "results": results,
        }
    if action == "stage_antigravity_task":
        raw_id = str(args.get("task_id", "")).strip()
        safe_id = "".join(ch for ch in raw_id if ch.isalnum() or ch in ("_", "-"))[:64]
        if not safe_id:
            return {"ok": False, "reason": "task_id is required (alphanumeric, _ or -)."}
        prompt = str(args.get("prompt", "")).strip()
        if not prompt:
            return {"ok": False, "reason": "prompt is required."}
        objective = str(args.get("objective", "")).strip()
        context = str(args.get("context", "")).strip()
        try:
            task_dir = _safe_workspace_path(f"antigravity_bridge/{safe_id}")
        except ValueError as err:
            return {"ok": False, "reason": str(err)}
        task_dir.mkdir(parents=True, exist_ok=True)
        prompt_file = task_dir / "prompt.md"
        meta_file = task_dir / "meta.json"
        body = (
            f"# Task: {objective or safe_id}\n\n"
            f"{f'## Context\n{context}\n\n' if context else ''}"
            f"## ChatGPT-Approved Implementation Prompt\n{prompt}\n"
        )
        encoded = body.encode("utf-8")
        if len(encoded) > MAX_WRITE_BYTES:
            return {"ok": False, "reason": f"Prompt exceeds {MAX_WRITE_BYTES} bytes limit."}
        prompt_file.write_bytes(encoded)
        meta_file.write_text(
            json.dumps(
                {
                    "task_id": safe_id,
                    "objective": objective,
                    "status": "STAGED_FOR_ANTIGRAVITY",
                    "prompt_path": str(prompt_file),
                    "result_path": str(task_dir / "result.md"),
                },
                indent=2,
            ),
            encoding="utf-8",
        )
        return {
            "ok": True,
            "status": "STAGED_FOR_ANTIGRAVITY",
            "task_id": safe_id,
            "prompt_path": f"antigravity_bridge/{safe_id}/prompt.md",
            "expected_result_path": f"antigravity_bridge/{safe_id}/result.md",
            "reason": (
                f"Staged approved prompt at antigravity_bridge/{safe_id}/prompt.md. "
                "Execute in Google Antigravity on Windows and write actual output/diff/logs to result.md "
                "before requesting ChatGPT review."
            ),
        }
    if action == "read_antigravity_result":
        raw_id = str(args.get("task_id", "")).strip()
        safe_id = "".join(ch for ch in raw_id if ch.isalnum() or ch in ("_", "-"))[:64]
        if not safe_id:
            return {"ok": False, "reason": "task_id is required."}
        try:
            result_file = _safe_workspace_path(f"antigravity_bridge/{safe_id}/result.md")
        except ValueError as err:
            return {"ok": False, "reason": str(err)}
        if not result_file.exists() or not result_file.is_file():
            return {
                "ok": True,
                "status": "AWAITING_ANTIGRAVITY_RESULT",
                "task_id": safe_id,
                "result": "",
                "reason": f"No result.md written yet at antigravity_bridge/{safe_id}/result.md.",
            }
        data = result_file.read_bytes()[:MAX_READ_BYTES]
        text = data.decode("utf-8", errors="replace").strip()
        return {
            "ok": True,
            "status": "RESULT_AVAILABLE" if text else "AWAITING_ANTIGRAVITY_RESULT",
            "task_id": safe_id,
            "truncated": result_file.stat().st_size > MAX_READ_BYTES,
            "result": text,
        }
    if action == "evolution_check_guard":
        paths = args.get("paths", [])
        if not isinstance(paths, list):
            return {"ok": False, "reason": "paths must be a list of file paths."}
        try:
            import evolution_runner  # local sibling module

            return evolution_runner.check_paths_guard([str(p) for p in paths])
        except Exception as err:
            return {"ok": False, "reason": f"Guard check failed: {err}"}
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
            if length <= 0 or length > MAX_WRITE_BYTES + 8192:
                self._send(400, {"ok": False, "reason": "Invalid Content-Length"})
                return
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
    parser = argparse.ArgumentParser(description="JARVIS X Windows PC Companion")
    parser.add_argument("--host", default="127.0.0.1", help="Bind address (default localhost only)")
    parser.add_argument("--port", type=int, default=int(os.environ.get("JARVIS_PC_PORT", "8787")))
    parsed = parser.parse_args()

    token = os.environ.get("JARVIS_PC_TOKEN") or secrets.token_urlsafe(24)
    print(f"JARVIS X PC Companion listening on http://{parsed.host}:{parsed.port}")
    print(f"Sandboxed workspace: {get_workspace_dir()}")
    if parsed.host != "127.0.0.1":
        print("WARNING: Non-localhost bind requested. Put behind HTTPS/VPN/Tailscale; do not expose to the public internet.")
    if not os.environ.get("JARVIS_PC_TOKEN"):
        print("Tip: set JARVIS_PC_TOKEN in your environment to reuse a persistent pairing token.")
    server = HTTPServer((parsed.host, parsed.port), build_handler(token))
    server.serve_forever()


if __name__ == "__main__":
    main()
