#!/usr/bin/env python3
"""Check the account switch's watcher and mover against the failures seen live.

Robustness pass of 12 Nov 2026. Same stubs as test_claude_wrapper_account_switch:
nothing reaches Anthropic or a real Vmux.

- idle socket: the app closes a client idle for about 2 s; the mover's probes take
  longer. The respawn must still arrive (it gave "Broken pipe" live, twice).
- buried limit: 8 lines follow the limit record, as Claude writes them; one scan of
  `cmux claude-account watch` must still move the session.
- refused respawn: the app refuses twice; later scans try again and the third works.
- one watcher: a second watcher waits for the first and takes over when it ends.

Run: CMUX_ACCOUNT_SWITCH_CLI=<built cmux CLI> python3 <this file>.
"""

from __future__ import annotations

import os
import sys
import json
import time
import socket
import tempfile
import threading
import subprocess

from pathlib import Path
from dataclasses import field, dataclass

from test_claude_wrapper_account_switch import (
    Checks,
    Harness,
    SESSION,
    app_env,
    base_env,
    log_lines,
    read_text,
    real_limit,
    build_harness,
    make_executable,
    write_session_record,
)

# What Claude wrote after the limit record of a real session (types and order).
AFTER_LIMIT = [
    {"type": "system", "subtype": "turn_duration", "isSidechain": False},
    {"type": "last-prompt", "lastPrompt": "x"},
    {"type": "ai-title", "aiTitle": "t"},
    {"type": "mode", "mode": "default"},
    {"type": "permission-mode", "permissionMode": "bypassPermissions"},
    {"type": "session-owner"},
    {"type": "atis-latch", "atis": True},
    {"type": "file-history-snapshot", "snapshot": {}},
]

SLOW_PROBE_CLAUDE = """#!/usr/bin/env bash
# Stub Claude whose probe takes 3 s, like the real haiku probe (2 to 4 s live).
if [[ " $* " == *" --safe-mode "* ]]; then
  sleep 3
  slot="${CLAUDE_SECURESTORAGE_CONFIG_DIR##*/}"
  [[ -n "${CLAUDE_SECURESTORAGE_CONFIG_DIR:-}" ]] || slot=default
  cat "$HOME/probe-$slot.jsonl"
fi
exit 0
"""


@dataclass
class StrictAppSocket:
    """A fake app socket with the real app's two habits that broke moves.

    It closes a client that sends nothing for `idle` seconds (measured on the
    real app: served at 1.8 s, closed by 2.5 s), and it refuses the first
    `refusals` respawn requests with an error reply.
    """

    path: Path
    idle: float = 1.5
    refusals: int = 0
    server: socket.socket | None = None
    respawns: list[dict[str, object]] = field(default_factory=list)

    def start(self) -> None:
        """Bind, listen and serve connections on a daemon thread."""
        self.server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.server.bind(str(self.path))
        self.server.listen(8)
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self) -> None:
        """Accept connections until the socket closes."""
        while self.server is not None:
            try:
                connection, _ = self.server.accept()
            except OSError:
                return
            worker = threading.Thread(target=self.answer, args=(connection,))
            worker.daemon = True
            worker.start()

    def answer(self, connection: socket.socket) -> None:
        """Reply to each request line; drop the client once it stays idle."""
        buffer = b""
        connection.settimeout(self.idle)
        with connection:
            while True:
                try:
                    chunk = connection.recv(65536)
                except TimeoutError:
                    return
                if not chunk:
                    return
                buffer += chunk
                while b"\n" in buffer:
                    raw, buffer = buffer.split(b"\n", 1)
                    connection.sendall(self.reply(raw.decode()))

    def reply(self, line: str) -> bytes:
        """Record a respawn request and return the answer to any request."""
        try:
            request = json.loads(line)
        except json.JSONDecodeError:
            return b"PONG\n" if line.strip() == "ping" else b"OK\n"
        answer: dict[str, object] = {"id": request.get("id"), "ok": True, "result": {}}
        if request.get("method") == "surface.respawn":
            self.respawns.append(request)
            if len(self.respawns) <= self.refusals:
                error = {"code": "internal_error", "message": "respawn refused"}
                answer = {"id": request.get("id"), "ok": False, "error": error}
        return json.dumps(answer).encode() + b"\n"

    def stop(self) -> None:
        """Close the listening socket."""
        if self.server is not None:
            self.server.close()
            self.server = None


def watcher_env(harness: Harness, socket_path: Path) -> dict[str, str]:
    """Return the watcher's environment: the app's minimal one plus its paths."""
    env = base_env(harness, socket_path)
    keep = ("CMUX_CLAUDE_HOOK_STATE_PATH", "VMUX_CLAUDE_ACCOUNTS_DIR")
    result = app_env(harness, env)
    result.update({key: env[key] for key in keep})
    result["CMUX_AGENT_LAUNCH_EXECUTABLE"] = str(harness.tmp / "real-bin/claude")
    return result


def write_live_session(harness: Harness, pid: int, transcript: list[str]) -> Path:
    """Write a transcript and a hook record of a live session that points at it."""
    path = harness.tmp / "transcript.jsonl"
    path.write_text("\n".join(transcript) + "\n", encoding="utf-8")
    write_session_record(harness, pid)
    store_path = harness.tmp / "hook-sessions.json"
    store = json.loads(store_path.read_text(encoding="utf-8"))
    store["sessions"][SESSION]["transcriptPath"] = str(path)
    # Any workspace: the watcher has no list of workspaces to look at.
    store["sessions"][SESSION]["workspaceId"] = "SOME-OTHER-WORKSPACE"
    store_path.write_text(json.dumps(store), encoding="utf-8")
    return path


def cli(env: dict[str, str], words: list[str], cwd: Path) -> None:
    """Run the CLI under test with `claude-account` words, ignoring its status."""
    argv = [os.environ["CMUX_ACCOUNT_SWITCH_CLI"], "claude-account", *words]
    subprocess.run(
        argv, cwd=cwd, env=env, capture_output=True, check=False, timeout=120
    )


def decisions(harness: Harness) -> list[dict[str, object]]:
    """Return the stored decisions of the accounts state."""
    state = json.loads(read_text(harness.accounts / "state.json") or "{}")
    return list(state.get("decisions", {}).values())


def scenario_idle_socket(checks: Checks) -> None:
    """Check the mover's respawn arrives although its probes outlast the socket."""
    with tempfile.TemporaryDirectory(prefix="vmux-acct-idle-") as directory:
        harness = build_harness(Path(directory))
        make_executable(harness.tmp / "real-bin/claude", SLOW_PROBE_CLAUDE)
        app = StrictAppSocket(path=harness.tmp / "app.sock")
        app.start()
        failed = subprocess.Popen(["/bin/sleep", "60"])
        path = write_live_session(harness, failed.pid, [real_limit()])
        words = ["move", "--session", SESSION, "--transcript", str(path)]
        words += ["--workspace", "SOME-OTHER-WORKSPACE", "--surface", "P"]
        cli(watcher_env(harness, app.path), words, harness.tmp)
        failed.kill()
        lines = log_lines(harness)
        broken = [line for line in lines if " move-failed " in line]
        checks.expect(len(app.respawns) == 1, f"idle: respawns {len(app.respawns)}")
        checks.expect(not broken, f"idle: {broken}")
        done = [entry for entry in decisions(harness) if entry.get("done")]
        checks.expect(len(done) == 1, f"idle: decisions {decisions(harness)}")
        app.stop()


def scenario_buried_limit(checks: Checks) -> None:
    """Check one scan moves a session whose limit record has 8 lines after it."""
    with tempfile.TemporaryDirectory(prefix="vmux-acct-buried-") as directory:
        harness = build_harness(Path(directory))
        app = StrictAppSocket(path=harness.tmp / "app.sock")
        app.start()
        failed = subprocess.Popen(["/bin/sleep", "60"])
        after = [json.dumps(line) for line in AFTER_LIMIT]
        transcript = [real_limit(), *after]
        old_filter = any('"status": "rejected"' in line for line in transcript[-6:])
        checks.expect(not old_filter, "buried: the 6-line filter should miss it")
        write_live_session(harness, failed.pid, transcript)
        env = watcher_env(harness, app.path)
        cli(env, ["watch", "--once"], harness.tmp)
        # A second scan must not move it again: the record is decided.
        cli(env, ["watch", "--once"], harness.tmp)
        failed.kill()
        checks.expect(len(app.respawns) == 1, f"buried: respawns {len(app.respawns)}")
        params = app.respawns[0].get("params") if app.respawns else {}
        workspace = params.get("workspace_id") if isinstance(params, dict) else None
        checks.expect(workspace == "SOME-OTHER-WORKSPACE", f"buried: {workspace}")
        alive = read_text(harness.accounts / "watch.alive").strip()
        checks.expect(alive.isdigit(), f"buried: heartbeat {alive!r}")
        app.stop()


def scenario_refused_respawn(checks: Checks) -> None:
    """Check a respawn the app refuses twice is tried again and then works."""
    with tempfile.TemporaryDirectory(prefix="vmux-acct-refused-") as directory:
        harness = build_harness(Path(directory))
        app = StrictAppSocket(path=harness.tmp / "app.sock", refusals=2)
        app.start()
        failed = subprocess.Popen(["/bin/sleep", "120"])
        write_live_session(harness, failed.pid, [real_limit()])
        env = watcher_env(harness, app.path)
        for scan in range(4):
            cli(env, ["watch", "--once"], harness.tmp)
            if scan == 0:
                # At once: too soon for a retry, nothing may be sent.
                cli(env, ["watch", "--once"], harness.tmp)
                checks.expect(len(app.respawns) == 1, "refused: retried at once")
            time.sleep(9)
        failed.kill()
        lines = log_lines(harness)
        refused = [line for line in lines if " move-failed " in line]
        checks.expect(len(app.respawns) == 3, f"refused: respawns {len(app.respawns)}")
        checks.expect(len(refused) == 2, f"refused: failures {refused}")
        done = [entry for entry in decisions(harness) if entry.get("done")]
        checks.expect(len(done) == 1, f"refused: decisions {decisions(harness)}")
        marks = [line for line in lines if " mark-out " in line]
        checks.expect(len(marks) == 1, f"refused: marked out {len(marks)} times")
        app.stop()


def scenario_one_watcher(checks: Checks) -> None:
    """Check a second watcher waits for the first and takes over when it ends."""
    with tempfile.TemporaryDirectory(prefix="vmux-acct-single-") as directory:
        harness = build_harness(Path(directory))
        app = StrictAppSocket(path=harness.tmp / "app.sock")
        app.start()
        env = watcher_env(harness, app.path)
        argv = [os.environ["CMUX_ACCOUNT_SWITCH_CLI"], "claude-account", "watch"]
        argv += ["--period", "2"]
        first = subprocess.Popen(argv, env=env, cwd=harness.tmp)
        time.sleep(2)
        second = subprocess.Popen(argv, env=env, cwd=harness.tmp)
        time.sleep(3)
        starts = [line for line in log_lines(harness) if " watch-start " in line]
        waits = [line for line in log_lines(harness) if " watch-waiting " in line]
        checks.expect(len(starts) == 1, f"single: two at once {starts}")
        checks.expect(len(waits) == 1, f"single: second did not wait {waits}")
        first.terminate()
        first.wait(timeout=10)
        time.sleep(2)
        starts = [line for line in log_lines(harness) if " watch-start " in line]
        checks.expect(len(starts) == 2, f"single: no takeover {starts}")
        second.terminate()
        second.wait(timeout=10)
        app.stop()


def main() -> int:
    """Run every scenario, print each failure, and return 1 on any."""
    if not os.environ.get("CMUX_ACCOUNT_SWITCH_CLI"):
        sys.stderr.write("set CMUX_ACCOUNT_SWITCH_CLI to a CLI built from this tree\n")
        return 2
    checks = Checks()
    scenario_idle_socket(checks)
    scenario_buried_limit(checks)
    scenario_refused_respawn(checks)
    scenario_one_watcher(checks)
    for failure in checks.failures:
        sys.stdout.write(f"FAIL {failure}\n")
    summary = f"{len(checks.failures)} failed\n" if checks.failures else "PASS\n"
    sys.stdout.write(summary)
    return 1 if checks.failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
