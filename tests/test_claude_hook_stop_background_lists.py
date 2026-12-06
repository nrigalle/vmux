#!/usr/bin/env python3
"""Vmux install A, items 5 and 11: the Stop hook keeps the background lists.

1. The CLI under test runs its real `claude-hook stop` with a payload that lists one
   running monitor, one finished shell and one session cron. The session's record in
   the hook store must keep both lists, bounded, with no command text.
2. Optional (CMUX_OLD_CLI_BIN): an older CLI then runs a Stop for another session on
   the same store file. It must load that file (not quarantine it) and keep the first
   session's record.

Run: CMUX_CLI_BIN=<new cmux> [CMUX_OLD_CLI_BIN=<installed cmux>] python3 <this file>.
"""

from __future__ import annotations

import os
import sys
import json
import uuid
import tempfile
import subprocess

from pathlib import Path

from test_claude_hook_stop_last_assistant import resolve_cmux_cli, CapturingSocketServer

# A task's command text: it must never reach the store.
COMMAND_TEXT = "curl -H x-api-key"


def stop_payload(session: str) -> dict[str, object]:
    """Return a Stop payload with background work, as Claude Code 2.1.325 sends it."""
    tasks = [
        {
            "id": "b1",
            "type": "monitor",
            "status": "running",
            "description": "watch the build",
            "command": COMMAND_TEXT,
        },
        {"id": "b2", "type": "shell", "status": "completed", "description": "ls"},
    ]
    cron = {"id": "c1", "schedule": "*/5 * * * *", "prompt": "check"}
    return {
        "session_id": session,
        "hook_event_name": "Stop",
        "cwd": "/",
        "background_tasks": tasks,
        "session_crons": [cron],
    }


def run_stop(cli: str, session: str, store: Path, home: str) -> None:
    """Run one Stop hook of `cli` against a recording socket and the store file."""
    workspace = str(uuid.uuid4()).upper()
    surface = str(uuid.uuid4()).upper()
    with CapturingSocketServer(workspace, surface) as server:
        env = {
            "HOME": home,
            "PATH": "/usr/bin:/bin",
            "TMPDIR": home,
            "CMUX_SOCKET_PATH": server.socket_path,
            "CMUX_WORKSPACE_ID": workspace,
            "CMUX_SURFACE_ID": surface,
            "CMUX_CLAUDE_HOOK_STATE_PATH": str(store),
            "CMUX_AGENT_HOOK_STATE_DIR": str(Path(home) / "hook-state"),
            "CMUX_CLI_SENTRY_DISABLED": "1",
            "CMUX_CLAUDE_HOOK_SENTRY_DISABLED": "1",
        }
        argv = [cli, "--socket", server.socket_path, "claude-hook", "stop"]
        payload = json.dumps(stop_payload(session))
        done = subprocess.run(
            argv,
            input=payload,
            text=True,
            capture_output=True,
            env=env,
            timeout=30,
            check=False,
        )
        if done.returncode != 0:
            message = f"{cli} stop failed: {done.returncode} {done.stderr[-400:]!r}"
            raise AssertionError(message)


def record_of(store: Path, session: str) -> dict[str, object]:
    """Return the session's record in the store file, empty when absent."""
    sessions = json.loads(store.read_text(encoding="utf-8")).get("sessions", {})
    return sessions.get(session, {})


def check_lists(store: Path, session: str) -> list[str]:
    """Return what is wrong with the stored lists of `session`."""
    record = record_of(store, session)
    tasks = record.get("backgroundTasksAtStop")
    crons = record.get("sessionCronsAtStop")
    problems: list[str] = []
    if not isinstance(tasks, list) or len(tasks) != 2:
        problems.append(f"tasks not stored: {tasks!r}")
    elif tasks[0].get("status") != "running" or tasks[0].get("type") != "monitor":
        problems.append(f"first task: {tasks[0]!r}")
    if crons != [{"id": "c1", "schedule": "*/5 * * * *"}]:
        problems.append(f"crons: {crons!r}")
    if COMMAND_TEXT in store.read_text(encoding="utf-8"):
        problems.append("a command text reached the store")
    return problems


def check_old_cli(old: str, store: Path, first: str, home: str) -> list[str]:
    """Return what goes wrong when an older CLI rewrites the store."""
    second = f"sess-{uuid.uuid4().hex}"
    run_stop(old, second, store, home)
    problems: list[str] = []
    if not store.exists():
        problems.append("the older CLI moved the store aside")
    quarantined = list(store.parent.glob(f".{store.name}.quarantined.*"))
    if quarantined:
        problems.append(f"quarantined: {[path.name for path in quarantined]}")
    if not record_of(store, first):
        problems.append("the older CLI dropped the new-format record")
    if not record_of(store, second):
        problems.append("the older CLI did not write its own record")
    return problems


def main() -> int:
    """Run the checks and print one line per problem."""
    cli = resolve_cmux_cli()
    old = os.environ.get("CMUX_OLD_CLI_BIN")
    session = f"sess-{uuid.uuid4().hex}"
    with tempfile.TemporaryDirectory(prefix="vmux-stop-lists-") as home:
        store = Path(home) / "claude-state.json"
        run_stop(cli, session, store, home)
        problems = check_lists(store, session)
        stored = record_of(store, session).get("backgroundTasksAtStop")
        sys.stdout.write(f"stored by {cli}: {json.dumps(stored)}\n")
        if old:
            problems += check_old_cli(old, store, session, home)
            kept = sorted(record_of(store, session))
            sys.stdout.write(f"after {old}: first record keys {kept}\n")
    for problem in problems:
        sys.stdout.write(f"FAIL: {problem}\n")
    if problems:
        return 1
    sys.stdout.write("PASS\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
