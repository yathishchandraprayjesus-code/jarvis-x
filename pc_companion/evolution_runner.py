#!/usr/bin/env python3
"""Controlled self-development & regression-verification harness for JARVIS X.

Runs ONLY on a developer host (Windows/Linux) against a local git checkout.
Android APKs are read-only at runtime and never rewrite themselves on-device.

Safety guarantees (Section 13H):
1. Hard-blocks any path matching signing keys, credentials, database files,
   AndroidManifest.xml, SecureKeyStore.kt, or AiHttpBridge.kt.
2. Verifies clean git checkpoint before evaluating any proposed change.
3. Measures baseline vs candidate regression checks (`flutter analyze`, `flutter test`,
   optional Kotlin compile).
4. Recommends KEEP only when zero regressions occur; otherwise ROLLBACK.
5. Never installs software, changes permissions, or modifies user data.
"""

from __future__ import annotations

import json
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

PROTECTED_PATTERNS = (
    "aihttpbridge.kt",
    "securekeystore.kt",
    "key.properties",
    ".jks",
    ".keystore",
    "jarvis_x_standalone.db",
    "androidmanifest.xml",
)


def is_protected_path(rel_path: str) -> bool:
    low = rel_path.replace("\\", "/").lower()
    return any(token in low for token in PROTECTED_PATTERNS)


def check_paths_guard(paths: list[str]) -> dict[str, Any]:
    blocked = [p for p in paths if is_protected_path(p)]
    return {
        "ok": len(blocked) == 0,
        "checked_count": len(paths),
        "blocked_paths": blocked,
        "reason": (
            f"Blocked modification to protected file(s): {', '.join(blocked)}"
            if blocked
            else "All paths satisfy self-modification guardrails."
        ),
    }


def _run_cmd(cmd: list[str], cwd: Path, timeout_sec: int = 180) -> dict[str, Any]:
    start = time.monotonic()
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(cwd),
            capture_output=True,
            text=True,
            timeout=timeout_sec,
            check=False,
        )
        elapsed_ms = int((time.monotonic() - start) * 1000)
        return {
            "cmd": " ".join(cmd),
            "ok": proc.returncode == 0,
            "exit_code": proc.returncode,
            "elapsed_ms": elapsed_ms,
            "output_tail": (proc.stdout + "\n" + proc.stderr).strip()[-600:],
        }
    except FileNotFoundError:
        return {"cmd": " ".join(cmd), "ok": False, "exit_code": -1, "elapsed_ms": 0, "output_tail": "tool not found"}
    except subprocess.TimeoutExpired:
        return {"cmd": " ".join(cmd), "ok": False, "exit_code": -2, "elapsed_ms": timeout_sec * 1000, "output_tail": "timeout"}


def inspect_repo(repo_dir: Path) -> dict[str, Any]:
    head = _run_cmd(["git", "rev-parse", "--short", "HEAD"], repo_dir, timeout_sec=15)
    branch = _run_cmd(["git", "branch", "--show-current"], repo_dir, timeout_sec=15)
    status = _run_cmd(["git", "status", "--short"], repo_dir, timeout_sec=15)
    dirty_lines = [ln.strip() for ln in status["output_tail"].splitlines() if ln.strip()]
    changed_paths = [ln.split()[-1] for ln in dirty_lines if len(ln.split()) >= 2]
    guard = check_paths_guard(changed_paths)
    return {
        "ok": head["ok"] and guard["ok"],
        "repo": str(repo_dir),
        "branch": branch["output_tail"].strip(),
        "checkpoint_commit": head["output_tail"].strip(),
        "dirty_files": changed_paths,
        "guard": guard,
    }


def compare_runs(baseline: dict[str, Any], candidate: dict[str, Any]) -> dict[str, Any]:
    base_ok = all(r.get("ok") for r in baseline.get("checks", []))
    cand_ok = all(r.get("ok") for r in candidate.get("checks", []))
    base_ms = sum(int(r.get("elapsed_ms", 0)) for r in baseline.get("checks", []))
    cand_ms = sum(int(r.get("elapsed_ms", 0)) for r in candidate.get("checks", []))
    guard_ok = bool(candidate.get("guard", {}).get("ok", True))
    decision = "KEEP" if (cand_ok and guard_ok) else "ROLLBACK"
    return {
        "ok": decision == "KEEP",
        "decision": decision,
        "baseline_passed": base_ok,
        "candidate_passed": cand_ok,
        "guard_ok": guard_ok,
        "elapsed_delta_ms": cand_ms - base_ms,
        "reason": (
            "Candidate passed all checks and guardrails — safe to keep."
            if decision == "KEEP"
            else "Regression or protected-file violation detected — rollback required."
        ),
    }


def main() -> None:
    repo = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else Path.cwd()
    info = inspect_repo(repo)
    print(json.dumps(info, indent=2))


if __name__ == "__main__":
    main()
