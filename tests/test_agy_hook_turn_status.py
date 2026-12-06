#!/usr/bin/env python3
"""An Antigravity turn with tool calls must end Idle, not stay Running.

agy fires its prompt hook (PreInvocation, mapped to prompt-submit) before every
model call of a turn and Stop once at its end. Seen live on 6 Dec 2026: one
prompt that read three files gave two prompt-submits and one stop, and the pane
stayed "Running" while agy sat idle. This replays that order through the CLI
against a fake socket and an isolated hook store: two turns, the first with two
model calls, each must settle Idle at its stop.
Needs a built CLI. Run: CMUX_CLI_BIN=<cmux> python3 tests/test_agy_hook_turn_status.py
"""

from __future__ import annotations

import sys
import json
import uuid
import tempfile
import subprocess

from pathlib import Path

from fake_socket_env import cli_environment
from test_claude_hook_clear_running_status import (
    HookSocketServer,
    resolve_cmux_cli,
)

TIMEOUT_S = 8


def run_hook(
    cli: str, socket: str, event: str, payload: dict[str, str], env: dict[str, str]
) -> None:
    """Run one `cmux hooks antigravity <event>` with its JSON payload on stdin."""
    done = subprocess.run(
        [cli, "--socket", socket, "hooks", "antigravity", event],
        input=json.dumps(payload),
        text=True,
        capture_output=True,
        env=env,
        timeout=TIMEOUT_S,
        check=False,
    )
    if done.returncode != 0:
        message = f"hooks antigravity {event} exited {done.returncode}: {done.stderr}"
        raise RuntimeError(message)


def lifecycle(store: Path, session: str) -> tuple[object, object]:
    """Give the stored (agentLifecycle, activePromptDepth) of one session."""
    sessions = json.loads(store.read_text(encoding="utf-8")).get("sessions", {})
    record = sessions.get(session, {}) if isinstance(sessions, dict) else {}
    return record.get("agentLifecycle"), record.get("activePromptDepth")


def main() -> int:
    """Replay two agy turns; print PASS or the first wrong state, exit 1 on it."""
    cli = resolve_cmux_cli()
    workspace = str(uuid.uuid4()).upper()
    surface = str(uuid.uuid4()).upper()
    session = str(uuid.uuid4())
    with (
        HookSocketServer(workspace_id=workspace, surface_id=surface) as server,
        tempfile.TemporaryDirectory(prefix="cmux-agy-turn-") as home,
    ):
        env = cli_environment(server.socket_path)
        env.update(
            {
                "HOME": home,
                "CMUX_WORKSPACE_ID": workspace,
                "CMUX_SURFACE_ID": surface,
                "CMUX_AGENT_HOOK_STATE_DIR": home,
                "CMUX_CLI_SENTRY_DISABLED": "1",
            }
        )
        store = Path(home) / "antigravity-hook-sessions.json"
        payload = {"session_id": session, "cwd": home}
        run_hook(cli, server.socket_path, "session-start", payload, env)
        for turn, calls in ((1, 2), (2, 1)):
            for _ in range(calls):
                run_hook(cli, server.socket_path, "prompt-submit", payload, env)
            running = lifecycle(store, session)
            run_hook(cli, server.socket_path, "stop", payload, env)
            settled = lifecycle(store, session)
            if running[0] != "running" or settled != ("idle", None):
                message = f"turn {turn}: running {running}, after stop {settled}"
                _ = sys.stdout.write(f"FAIL: {message}\n")
                return 1
    _ = sys.stdout.write("PASS: agy turns with several model calls settle Idle\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
