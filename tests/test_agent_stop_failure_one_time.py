#!/usr/bin/env python3
"""A failed stop writes its error rows with one shared time and the provider's message, for Claude and Codex.

The CLI runs its real Stop hook against a socket that records every journal row. The socket waits
before it acknowledges the first row, so rows that each took their own clock time would differ.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import time
import uuid

from agent_notification_test_utils import journal_draft
from test_claude_hook_stop_last_assistant import CapturingSocketServer, resolve_cmux_cli

ACK_DELAY_SECONDS = 0.05


class SlowFirstRowServer(CapturingSocketServer):
    """Records commands like its parent, and acknowledges the first journal row late."""

    def __init__(self, workspace_id: str, surface_id: str) -> None:
        super().__init__(workspace_id, surface_id)
        self.delayed = False

    def _response_for(self, line: str) -> str | None:
        if line.startswith("agent_journal_append ") and not self.delayed:
            self.delayed = True
            time.sleep(ACK_DELAY_SECONDS)
        # The hook asks which terminal it runs in: always the test's terminal.
        if line.startswith("{"):
            request = json.loads(line)
            if request.get("method") == "agent.resolve_delivery_target":
                result = {"source": "surface", "workspace_id": self.workspace_id, "surface_id": self.surface_id}
                return json.dumps({"id": request.get("id"), "ok": True, "result": result})
        return super()._response_for(line)


def error_rows(commands: list[str], surface_id: str) -> list[dict]:
    """The error rows the hook journaled for the terminal, in order."""
    drafts = [draft for command in commands if (draft := journal_draft(command)) is not None]
    return [draft for draft in drafts if draft["kind"] == "agent.error.reported" and draft.get("surface_id") == surface_id]


def run_hook(arguments: list[str], payload: dict, extra_env: dict[str, str]) -> list[dict]:
    """Runs one hook call against a recording socket and returns its error rows."""
    workspace_id = str(uuid.uuid4()).upper()
    surface_id = str(uuid.uuid4()).upper()
    with SlowFirstRowServer(workspace_id, surface_id) as server, tempfile.TemporaryDirectory() as home:
        env = {
            "HOME": home, "PATH": "/usr/bin:/bin", "TMPDIR": home,
            "CMUX_SOCKET_PATH": server.socket_path, "CMUX_WORKSPACE_ID": workspace_id, "CMUX_SURFACE_ID": surface_id,
            "CMUX_CLAUDE_HOOK_STATE_PATH": os.path.join(home, "claude-state.json"),
            "CMUX_AGENT_HOOK_STATE_DIR": os.path.join(home, "hook-state"),
            "CMUX_CLI_SENTRY_DISABLED": "1", "CMUX_CLAUDE_HOOK_SENTRY_DISABLED": "1",
        }
        env.update(extra_env)
        proc = subprocess.run(
            [resolve_cmux_cli(), "--socket", server.socket_path, *arguments],
            input=json.dumps(payload), text=True, capture_output=True, env=env, timeout=20, check=False,
        )
        if proc.returncode != 0:
            raise AssertionError(f"hook failed: {proc.returncode} {proc.stderr!r}")
        return error_rows(server.commands, surface_id)


def check(name: str, rows: list[dict], message: str) -> list[str]:
    """The problems found in one hook's rows: exactly two rows, one time, the message in both."""
    problems = []
    if len(rows) != 2:
        problems.append(f"{name}: expected 2 error rows, got {len(rows)}")
    if len({row["occurred_at_ms"] for row in rows}) != 1:
        problems.append(f"{name}: rows have different times {[row['occurred_at_ms'] for row in rows]}")
    if any(message not in (row.get("detail") or "") for row in rows):
        problems.append(f"{name}: details {[row.get('detail') for row in rows]} lack {message!r}")
    print(f"{name}: rows={len(rows)} times={[row['occurred_at_ms'] for row in rows]} details={[row.get('detail') for row in rows]}")
    return problems


def main() -> int:
    claude_message = "You've hit your usage limit · resets 9am"
    claude = run_hook(["claude-hook", "stop"], {
        "session_id": f"sess-{uuid.uuid4().hex}", "hook_event_name": "StopFailure", "cwd": "/tmp",
        "error": "rate_limit", "last_assistant_message": claude_message,
    }, {})
    codex_message = "You have hit your usage limit."
    codex = run_hook(["hooks", "codex", "stop"], {
        "session_id": f"codex-{uuid.uuid4().hex}", "turn_id": f"turn-{uuid.uuid4().hex}", "cwd": "/tmp",
        "hook_event_name": "Stop", "type": "error", "message": codex_message,
    }, {})
    problems = check("claude", claude, claude_message) + check("codex", codex, codex_message)
    for problem in problems:
        print(f"FAIL: {problem}")
    if problems:
        return 1
    print("PASS: one failed stop, one time and the provider's message in both rows, for Claude and Codex")
    return 0


if __name__ == "__main__":
    sys.exit(main())
