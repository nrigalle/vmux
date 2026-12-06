#!/usr/bin/env python3
r"""Vmux install A, fix round 1: the submit check of `cmux send` and `paste --submit`.

The real CLI runs against a fake app socket that answers `surface.input_state` from a
script, and a hook store whose record points at a transcript the test writes. Each
scenario checks the exit code, the printed outcome and the extra Enter presses:

- the box empty at the first read: `sent (box empty)` at once, no extra press;
- a draft of one length: Enter again, 3 times at most, then "typed but not sent"
  with the repair line; a draft that goes after one press: sent;
- a draft whose length changes (someone typing): no extra press;
- `unknown` (a 5-row pane): never a press, the transcript decides, else `unverified`;
- `--prove` and a young session: `sent (proven)` from the transcript;
- a slash command with `--prove` and no record: `sent (box empty)`, fast;
- `send "\nfoo"` and `send --force`: no check; a shell pane with no record: nothing,
  and at once (fix round 2: no 0.4 s wait there).

Fix round 2 adds:
- P2-A: a 1.2 MB transcript whose only prompt is at its start is not a new seat: the box
  check, not the proof; a small transcript with no prompt yet still takes the proof;
- P2-B: with no Claude record, an extra Enter only when the app saw an agent with an
  empty box before the send; `agent: false` or a box not empty before: no press, no
  error (`unverified`).

Run: CMUX_CLI_BIN=<new cmux> python3 <this file>.
"""

from __future__ import annotations

import os
import sys
import json
import time
import uuid
import socket
import tempfile
import threading
import subprocess

from pathlib import Path
from typing import cast, final
from dataclasses import dataclass
from datetime import UTC, datetime

State = dict[str, object]
WORKSPACE = str(uuid.uuid4()).upper()
TEXT = "From the lead: run the tests and report"


def stamp(seconds: float) -> str:
    """Return an ISO 8601 UTC time with milliseconds, as Claude writes it."""
    moment = datetime.fromtimestamp(seconds, UTC)
    millis = moment.microsecond // 1000
    return moment.strftime("%Y-%m-%dT%H:%M:%S.") + f"{millis:03d}Z"


def prompt_record(text: str, at: float) -> str:
    """Return one transcript prompt record."""
    record: State = {"type": "user", "isSidechain": False, "timestamp": stamp(at)}
    record["message"] = {"role": "user", "content": text}
    return json.dumps(record)


@final
class ScriptedApp:
    """A fake app socket: scripted input states after the send, Enter keys counted."""

    def __init__(
        self, surface: str, states: list[State], root: Path, before: State | None
    ) -> None:
        self.surface: str = surface
        self.states: list[State] = states
        self.before: State = before or {"state": "empty", "agent": True}
        self.path: str = str(root / "app.sock")
        self.sent: bool = False
        self.keys: int = 0
        self.lock: threading.Lock = threading.Lock()
        self.server: socket.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)

    def start(self) -> None:
        """Listen and answer connections on daemon threads."""
        self.server.bind(self.path)
        self.server.listen(8)
        threading.Thread(target=self.accept, daemon=True).start()

    def stop(self) -> None:
        """Close the listening socket."""
        self.server.close()

    def accept(self) -> None:
        """Hand each connection to its own thread until the socket closes."""
        while True:
            try:
                connection, _ = self.server.accept()
            except OSError:
                return
            threading.Thread(target=self.serve, args=(connection,), daemon=True).start()

    def serve(self, connection: socket.socket) -> None:
        """Answer each request line of one connection."""
        buffer: bytes = b""
        with connection:
            while chunk := connection.recv(65536):
                buffer += chunk
                while b"\n" in buffer:
                    raw, _, buffer = buffer.partition(b"\n")
                    answer = self.reply(raw.decode())
                    connection.sendall(answer.encode() + b"\n")

    def reply(self, line: str) -> str:
        """Answer one request line: v1 lines get OK, v2 requests a scripted result."""
        if not line.startswith("{"):
            return "OK"
        request = cast("State", json.loads(line))
        result: State = {"surface_id": self.surface}
        with self.lock:
            result.update(self.result_for(str(request.get("method"))))
        return json.dumps({"id": request.get("id"), "ok": True, "result": result})

    def result_for(self, method: str) -> State:
        """Return the result of one method; the caller holds the lock."""
        if method in {"surface.send_text", "terminal.paste"}:
            self.sent = True
            return {"submitted": True}
        if method == "surface.send_key":
            self.keys += 1
            return {}
        if method != "surface.input_state":
            return {}
        # Before the send: never blocking, so the draft guard lets the text through.
        if not self.sent:
            return {"blocks_typing": False, **self.before}
        state = self.states[0] if len(self.states) == 1 else self.states.pop(0)
        return {"agent": True, "blocks_typing": False, **state}


@dataclass(frozen=True)
class Scenario:
    """One send and what must come of it."""

    keys: int
    name: str
    exit_code: int
    argv: list[str]
    max_seconds: float
    states: list[State]
    outcome: str | None
    young: bool = False
    record: bool = True
    prompt: bool = True
    transcript_bytes: int = 0
    before: State | None = None
    proof_after: float | None = None


def oldest_own_pid() -> int:
    """Return the pid of this user's oldest process (started long before the test)."""
    uid = str(os.getuid())
    done = subprocess.run(
        ["/usr/bin/pgrep", "-o", "-u", uid], capture_output=True, text=True, check=True
    )
    return int(done.stdout.split()[0])


def write_store(home: Path, surface: str, transcript: Path, *, young: bool) -> Path:
    """Write a hook store with one live Claude record for `surface`."""
    now = time.time()
    session = str(uuid.uuid4())
    record: State = {"sessionId": session, "workspaceId": WORKSPACE}
    record.update({"surfaceId": surface, "transcriptPath": str(transcript)})
    record.update({"startedAt": now, "updatedAt": now})
    record["pid"] = os.getpid() if young else oldest_own_pid()
    store = home / "claude-hook-sessions.json"
    store.write_text(json.dumps({"version": 1, "sessions": {session: record}}))
    return store


def append_proof(transcript: Path, delay: float) -> None:
    """Append, after `delay` seconds, the prompt record Claude writes for TEXT."""
    time.sleep(delay)
    with transcript.open("a", encoding="utf-8") as handle:
        _ = handle.write(prompt_record(TEXT, time.time()) + "\n")


def write_transcript(transcript: Path, scenario: Scenario) -> None:
    """Write an hour-old prompt (unless none), then replies up to the given size."""
    start = time.time() - 3_600
    lines = [prompt_record("an older prompt", start)] if scenario.prompt else []
    size = sum(len(line) + 1 for line in lines)
    reply: State = {"type": "assistant", "timestamp": stamp(start + 1)}
    words = [{"type": "text", "text": "x" * 900}]
    reply["message"] = {"role": "assistant", "content": words}
    filler = json.dumps(reply)
    while size < scenario.transcript_bytes:
        lines.append(filler)
        size += len(filler) + 1
    _ = transcript.write_text("".join(line + "\n" for line in lines))


def environment(app: ScriptedApp, home: Path, scenario: Scenario) -> dict[str, str]:
    """Return the CLI's environment, with a hook store when the scenario has one."""
    transcript = home / "transcript.jsonl"
    write_transcript(transcript, scenario)
    store = home / "none.json"
    if scenario.record:
        store = write_store(home, app.surface, transcript, young=scenario.young)
    if scenario.proof_after is not None:
        args = (transcript, scenario.proof_after)
        threading.Thread(target=append_proof, args=args, daemon=True).start()
    env = {"HOME": str(home), "PATH": "/usr/bin:/bin", "TMPDIR": str(home)}
    env.update({"CMUX_SOCKET_PATH": app.path, "CMUX_WORKSPACE_ID": WORKSPACE})
    env.update({"CMUX_CLAUDE_HOOK_STATE_PATH": str(store)})
    env.update({"CMUX_CLI_SENTRY_DISABLED": "1"})
    env["VMUX_CLAUDE_ACCOUNTS_DIR"] = str(home / "accounts")
    return env


def judge(
    scenario: Scenario, done: subprocess.CompletedProcess[str], keys: int, took: float
) -> list[str]:
    """Return what went wrong in one finished scenario."""
    lines = [line for line in done.stderr.splitlines() if line.startswith("submit")]
    outcome = lines[-1].removeprefix("submit check: ") if lines else None
    problems: list[str] = []
    if done.returncode != scenario.exit_code:
        tail = done.stderr.strip()[-300:]
        problems.append(f"exit {done.returncode}, want {scenario.exit_code}: {tail}")
    if outcome != scenario.outcome:
        problems.append(f"outcome {outcome!r}, want {scenario.outcome!r}")
    if keys != scenario.keys:
        problems.append(f"{keys} extra Enter presses, want {scenario.keys}")
    if took > scenario.max_seconds:
        problems.append(f"took {took:.1f} s, more than {scenario.max_seconds} s")
    stuck = "typed but not sent" in done.stderr
    if stuck and "cmux send-key --surface" not in done.stderr:
        problems.append("the error does not name the repair")
    return [f"{scenario.name}: {problem}" for problem in problems]


def run(cli: str, scenario: Scenario) -> list[str]:
    """Run one scenario against a fresh fake app and return what went wrong."""
    surface = str(uuid.uuid4()).upper()
    with tempfile.TemporaryDirectory(prefix="vmux-submit-") as folder:
        home = Path(folder)
        app = ScriptedApp(surface, list(scenario.states), home, scenario.before)
        app.start()
        env = environment(app, home, scenario)
        argv = [cli, "--socket", app.path]
        argv += [part.replace("@S", surface) for part in scenario.argv]
        began = time.monotonic()
        done = subprocess.run(
            argv, capture_output=True, text=True, env=env, timeout=60, check=False
        )
        took = time.monotonic() - began
        app.stop()
    problems = judge(scenario, done, app.keys, took)
    summary = f"exit {done.returncode}, {app.keys} presses, {took:.1f} s"
    sys.stdout.write(f"{scenario.name}: {summary}\n")
    return problems


def send(*words: str) -> list[str]:
    """Return a `send` command line for the scenario's pane."""
    return ["send", *words[:-1], "--surface", "@S", words[-1]]


DRAFT: State = {"state": "draft", "draft_length": 40}
OTHER: State = {"state": "draft", "draft_length": 44}
EMPTY: State = {"state": "empty"}
UNKNOWN: State = {"state": "unknown"}
SHELL: State = {"state": "unknown", "agent": False}
LINE = TEXT + "\\n"
BOX_EMPTY = "sent (box empty)"
PROVEN = "sent (proven)"

SCENARIOS = [
    Scenario(
        keys=0,
        name="empty at once",
        exit_code=0,
        argv=send(LINE),
        max_seconds=3,
        states=[EMPTY],
        outcome=BOX_EMPTY,
    ),
    Scenario(
        keys=3,
        name="draft stays",
        exit_code=1,
        argv=send(LINE),
        max_seconds=8,
        states=[DRAFT],
        outcome=None,
    ),
    Scenario(
        keys=1,
        name="draft goes after one press",
        exit_code=0,
        argv=send(LINE),
        max_seconds=5,
        states=[DRAFT, DRAFT, EMPTY],
        outcome=BOX_EMPTY,
    ),
    Scenario(
        keys=0,
        name="someone types",
        exit_code=1,
        argv=send(LINE),
        max_seconds=5,
        states=[DRAFT, OTHER],
        outcome=None,
    ),
    Scenario(
        keys=0,
        name="unknown, proof comes",
        exit_code=0,
        argv=send(LINE),
        max_seconds=12,
        states=[UNKNOWN],
        outcome=PROVEN,
        proof_after=2,
    ),
    Scenario(
        keys=0,
        name="unknown, no proof",
        exit_code=0,
        argv=send(LINE),
        max_seconds=25,
        states=[UNKNOWN],
        outcome="unverified",
    ),
    Scenario(
        keys=0,
        name="--prove",
        exit_code=0,
        argv=send("--prove", LINE),
        max_seconds=12,
        states=[EMPTY],
        outcome=PROVEN,
        proof_after=2,
    ),
    Scenario(
        keys=0,
        name="young session proves",
        exit_code=0,
        argv=send(LINE),
        max_seconds=12,
        states=[EMPTY],
        outcome=PROVEN,
        young=True,
        proof_after=2,
    ),
    Scenario(
        keys=0,
        name="command, no record",
        exit_code=0,
        argv=send("--prove", "/model claude-opus-5-5\\n"),
        max_seconds=6,
        states=[EMPTY],
        outcome=BOX_EMPTY,
    ),
    Scenario(
        keys=0,
        name="leading newline",
        exit_code=0,
        argv=send("\\nfoo"),
        max_seconds=3,
        states=[DRAFT],
        outcome=None,
    ),
    Scenario(
        keys=0,
        name="--force",
        exit_code=0,
        argv=send("--force", LINE),
        max_seconds=3,
        states=[DRAFT],
        outcome=None,
    ),
    Scenario(
        keys=0,
        name="paste, empty",
        exit_code=0,
        argv=["paste", "--submit", "--surface", "@S", TEXT],
        max_seconds=3,
        states=[EMPTY],
        outcome=BOX_EMPTY,
    ),
    Scenario(
        keys=0,
        name="Claude box, no record",
        exit_code=0,
        argv=send(LINE),
        max_seconds=3,
        states=[EMPTY],
        outcome=BOX_EMPTY,
        record=False,
    ),
    Scenario(
        keys=0,
        name="shell, no record",
        exit_code=0,
        argv=send("ls\\n"),
        max_seconds=0.2,
        states=[SHELL],
        outcome=None,
        record=False,
    ),
    Scenario(
        keys=0,
        name="P2-A 1.2 MB, prompt only at its start",
        exit_code=0,
        argv=send(LINE),
        max_seconds=3,
        states=[EMPTY],
        outcome=BOX_EMPTY,
        transcript_bytes=1_250_000,
    ),
    Scenario(
        keys=0,
        name="P2-A small, no prompt yet",
        exit_code=0,
        argv=send(LINE),
        max_seconds=12,
        states=[EMPTY],
        outcome=PROVEN,
        prompt=False,
        proof_after=2,
    ),
    Scenario(
        keys=0,
        name="P2-B no record, agent false, draft",
        exit_code=0,
        argv=send(LINE),
        max_seconds=3,
        states=[{**DRAFT, "agent": False}],
        outcome="unverified",
        record=False,
        before={"state": "empty", "agent": False},
    ),
    Scenario(
        keys=0,
        name="P2-B no record, agent, box not empty before",
        exit_code=0,
        argv=send(LINE),
        max_seconds=3,
        states=[DRAFT],
        outcome="unverified",
        record=False,
        before={"state": "unknown", "agent": True},
    ),
    Scenario(
        keys=3,
        name="P2-B no record, agent, box empty before",
        exit_code=1,
        argv=send(LINE),
        max_seconds=8,
        states=[DRAFT],
        outcome=None,
        record=False,
    ),
]


def main() -> int:
    """Run every scenario and print one line per problem."""
    cli = os.environ.get("CMUX_CLI_BIN", "")
    if not cli:
        sys.stderr.write("set CMUX_CLI_BIN to a CLI built from this tree\n")
        return 2
    problems: list[str] = []
    for scenario in SCENARIOS:
        problems += run(cli, scenario)
    for problem in problems:
        sys.stdout.write(f"FAIL: {problem}\n")
    sys.stdout.write("PASS\n" if not problems else f"{len(problems)} failed\n")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
