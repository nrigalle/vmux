#!/usr/bin/env python3
"""The built CLI's inject-settings output must take the wrapper's fast path.

The Claude wrapper skips its Node validation only for the exact document
`cmux hooks claude inject-settings` prints. If the CLI's document changes
without the wrapper's copy, launches stay correct (Node validates the new
document) but silently lose the fast path. This test runs the built CLI and
fails on that drift.
"""

from __future__ import annotations

import os
import sys
import glob
import json
import shutil
import subprocess

from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from node_runtime import ensure_node_on_path  # noqa: E402
from test_claude_wrapper_hooks import run_generated_settings_case  # noqa: E402


def resolve_cmux_cli() -> str:
    explicit = os.environ.get("CMUX_CLI_BIN") or os.environ.get("CMUX_CLI")
    if explicit and os.path.exists(explicit) and os.access(explicit, os.X_OK):
        return explicit

    candidates = glob.glob(
        os.path.expanduser("~/Library/Developer/Xcode/DerivedData/*/Build/Products/Debug/cmux")
    )
    candidates.extend(glob.glob("/tmp/cmux-*/Build/Products/Debug/cmux"))
    candidates = [path for path in candidates if os.access(path, os.X_OK)]
    if candidates:
        candidates.sort(key=os.path.getmtime, reverse=True)
        return candidates[0]

    in_path = shutil.which("cmux")
    if in_path:
        return in_path

    raise RuntimeError("Unable to find cmux CLI binary. Set CMUX_CLI_BIN.")


def inject_settings(cli: str, seat: str, gate: str = "") -> str:
    """Print the CLI's settings document for a TEAM_SEAT and idle gate opt-in."""
    env = {"HOME": str(Path.home()), "PATH": "/usr/bin:/bin"}
    env |= {"CMUX_CLI_SENTRY_DISABLED": "1"} | ({"TEAM_SEAT": seat} if seat else {})
    env |= {"CMUX_TEAM_IDLE_GATE": gate} if gate else {}
    command = [cli, "hooks", "claude", "inject-settings"]
    done = subprocess.run(command, env=env, capture_output=True, text=True, check=False)
    return done.stdout


def team_seat_failures(cli: str) -> list[str]:
    """Check a team seat's document: built by the CLI, standard for the wrapper, gated.

    With TEAM_SEAT naming a seat and CMUX_TEAM_IDLE_GATE=1 the CLI adds the idle gate to
    Stop, and the wrapper takes that exact document on its fast path. Counter-example
    (TEAM-REVIEW finding 9): TEAM_SEAT alone, as a running team's seats have it, gets
    no gate: the plain document with only prompt suggestions turned off (build-4b).
    """
    plain, seat = inject_settings(cli, ""), inject_settings(cli, "TEAM-CMD", "1")
    failures: list[str] = []
    if "team idle-gate" in plain or "team idle-gate" not in seat:
        failures.append("the idle gate must be in an opted-in seat's document only")
    pane = json.loads(plain) | {"promptSuggestionEnabled": False}
    if json.loads(inject_settings(cli, "TEAM-CMD")) != pane:
        failures.append("TEAM_SEAT alone must give the plain document, suggestions off")
    outcome = run_generated_settings_case(
        seat, {"TEAM_SEAT": "TEAM-CMD", "CMUX_TEAM_IDLE_GATE": "1"}
    )
    code, _argv, stderr, settings_text, validations = outcome
    if code != 0 or settings_text != seat.rstrip("\n"):
        failures.append(f"team seat: wrapper exit {code}, document changed: {stderr}")
    if validations != 0:
        failures.append("team seat: the CLI's document took the Node path")
    return failures


def main() -> int:
    if ensure_node_on_path() is None:
        print("SKIP: node runtime not found; wrapper fakes exec node")
        return 0

    cli = resolve_cmux_cli()
    env = {
        "HOME": os.environ.get("HOME", "/tmp"),
        "PATH": "/usr/bin:/bin",
        "CMUX_CLI_SENTRY_DISABLED": "1",
    }
    generated = subprocess.run(
        [cli, "hooks", "claude", "inject-settings"],
        env=env,
        capture_output=True,
        text=True,
        check=False,
        timeout=30,
    )
    if generated.returncode != 0 or not generated.stdout:
        print(f"FAIL: {cli} hooks claude inject-settings exited {generated.returncode}: {generated.stderr}")
        return 1

    code, _argv, stderr, settings_text, validations = run_generated_settings_case(generated.stdout)
    failures: list[str] = []
    if code != 0:
        failures.append(f"wrapper exited {code}: {stderr}")
    if settings_text != generated.stdout.rstrip("\n"):
        failures.append("Claude did not receive the CLI's settings document unchanged")
    if validations != 0:
        failures.append(
            "the CLI's inject-settings document took the Node validation path; update "
            "cmux_claude_build_standard_hook_settings in Resources/bin/cmux-claude-wrapper "
            "and generated_claude_hook_settings in tests/test_claude_wrapper_hooks.py "
            "to match CLI/CMUXCLI+ClaudeHookSettings.swift"
        )

    failures.extend(team_seat_failures(cli))
    if failures:
        print("FAIL: generated settings fast path")
        for failure in failures:
            print(f"- {failure}")
        return 1
    print(f"PASS: {cli} inject-settings output takes the wrapper fast path")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
