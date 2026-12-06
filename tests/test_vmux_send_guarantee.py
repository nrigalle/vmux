#!/usr/bin/env python3
r"""Vmux install A2: the send guarantee of `cmux send` and `cmux paste --submit`.

The real CLI runs against a fake app socket. The fake answers `surface.input_state`
and `surface.read_text` per pane, counts typed text and Enter presses, and keeps an
event bus: an Enter press that "takes" adds an `agent.hook.UserPromptSubmit` event,
which `events.stream` then replays. A pane can also get a real process in the
foreground of a terminal of its own, named `codex` or `zsh` and carrying the pane's
`CMUX_SURFACE_ID`, so the CLI's process rule works as in a real pane. Each scenario
checks the exit code, the last stdout line, what was typed and the Enter presses:

- Enter goes apart from the text, and the agent's event decides;
- an Enter lost once, in a box that reads `draft` or `unknown` (the 6-row pane):
  pressed again;
- a longer prompt warns (a merged draft), a shorter one fails;
- a live Codex the app does not know yet (NS-PRECOND) is checked, and never typed
  over when a menu or a draft is there; a shell in the foreground is typed as before;
- `--to` over three panes: all typed before the wait, one line each and a summary,
  events of other panes ignored, exit 1 when one fails;
- the stream refused gives `UNVERIFIED`, never `OK`; `--no-wait`; a dialog;
  `paste --submit`; a slash command keeps install A's rule.

Run: CMUX_CLI_BIN=<cmux> python3 <this file>.
"""

from __future__ import annotations

import os
import re
import pty
import sys
import json
import time
import uuid
import signal
import socket
import tempfile
import threading
import subprocess

from pathlib import Path
from typing import cast, final
from dataclasses import field, dataclass

State = dict[str, object]
WORKSPACE = str(uuid.uuid4()).upper()
TEXT = "From the lead: run the tests and report back"
TYPED = -1
# Claude's prompt glyph and its no-break space, and Codex's, by code point.
GLYPH = chr(0x276F) + chr(0x00A0)
CODEX_GLYPH = chr(0x203A)
RULE = chr(0x2500) * 40


def new_surface() -> str:
    """Return a fresh upper-cased pane id."""
    return str(uuid.uuid4()).upper()


@dataclass
class Pane:
    """One fake pane: its box before and after the typing, and what each Enter does.

    `enters` holds, per Enter press, None for a lost Enter, TYPED for a submit of what
    was typed, or a prompt length. `process` names the program to run in the
    foreground of a terminal of the pane's own, if any.
    """

    after: State
    before: State
    screen: str | None = None
    process: str | None = None
    surface: str = field(default_factory=new_surface)
    enters: list[int | None] = field(default_factory=list[int | None])


@final
class FakeApp:
    """A fake app socket: panes, typed text, Enter presses and an event bus."""

    def __init__(self, panes: list[Pane], root: Path, *, refuse_stream: bool) -> None:
        """Prepare the panes and the listening socket; nothing is typed yet."""
        self.streams: int = 0
        self.sequence: int = 1000
        self.taken: set[str] = set()
        self.events: list[State] = []
        self.ttys: dict[str, str] = {}
        self.path: str = str(root / "app.sock")
        self.refuse_stream: bool = refuse_stream
        self.lock: threading.Lock = threading.Lock()
        self.panes: dict[str, Pane] = {pane.surface: pane for pane in panes}
        self.keys: dict[str, int] = dict.fromkeys(self.panes, 0)
        self.typed: dict[str, list[str]] = {pane.surface: [] for pane in panes}
        self.server: socket.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)

    def start(self) -> None:
        """Listen and answer connections on daemon threads."""
        self.server.bind(self.path)
        self.server.listen(16)
        threading.Thread(target=self.accept, daemon=True).start()

    def stop(self) -> None:
        """Close the listening socket."""
        self.server.close()

    def accept(self) -> None:
        """Hand each connection to its own thread until the socket closes."""
        while True:
            try:
                connection = self.server.accept()[0]
            except OSError:
                return
            serve = threading.Thread(target=self.serve, args=(connection,))
            serve.daemon = True
            serve.start()

    def serve(self, connection: socket.socket) -> None:
        """Answer each request line of one connection; a stream gets its frames."""
        buffer: bytes = b""
        with connection:
            try:
                while chunk := connection.recv(65536):
                    buffer += chunk
                    while b"\n" in buffer:
                        raw, _, buffer = buffer.partition(b"\n")
                        for answer in self.reply(raw.decode()):
                            connection.sendall(answer.encode() + b"\n")
            except OSError:
                return

    def reply(self, line: str) -> list[str]:
        """Answer one request line: v1 gets OK, a stream its frames, v2 a result."""
        if not line.startswith("{"):
            return ["OK"]
        request = cast("State", json.loads(line))
        method = str(request.get("method"))
        params = cast("State", request.get("params") or {})
        with self.lock:
            if method == "events.stream":
                return self.stream(params)
            result = self.result_for(method, params)
        return [json.dumps({"id": request.get("id"), "ok": True, "result": result})]

    def stream(self, params: State) -> list[str]:
        """Return the ack and replay of a stream request; the caller holds the lock."""
        self.streams += 1
        if self.refuse_stream:
            error = {"code": "denied", "message": "event stream denied"}
            return [json.dumps({"type": "error", "ok": False, "error": error})]
        after = params.get("after_seq")
        replay: list[State] = []
        if isinstance(after, int):
            replay = [e for e in self.events if cast("int", e["seq"]) > after]
        resume = {"latest_seq": self.sequence, "gap": False, "after_seq": after}
        ack = {"type": "ack", "replay_count": len(replay), "resume": resume}
        return [json.dumps(ack), *(json.dumps(event) for event in replay)]

    def emit(self, surface: str, length: int) -> None:
        """Add both phases of one submit event to the bus; the caller holds the lock."""
        for phase in ("received", "completed"):
            self.sequence += 1
            payload = {"_source": "claude", "phase": phase, "prompt_length": length}
            event: State = {"type": "event", "name": "agent.hook.UserPromptSubmit"}
            event.update({"seq": self.sequence, "surface_id": surface})
            event["payload"] = payload
            self.events.append(event)

    def result_for(self, method: str, params: State) -> State:
        """Return the result of one v2 method; the caller holds the lock."""
        surface = str(params.get("surface_id") or next(iter(self.panes)))
        pane = self.panes[surface]
        result: State = {"surface_id": surface, "workspace_id": WORKSPACE}
        if method in {"surface.send_text", "terminal.paste"}:
            key = str(params.get("submit_key", ""))
            self.typed[surface].append(str(params.get("text")) + "|" + key)
            # A foreign pane's submit, same length: it must not count for this one.
            self.emit(new_surface(), len(TEXT))
        elif method == "surface.send_key":
            self.press(pane)
        elif method == "surface.input_state":
            result.update({"agent": True, "blocks_typing": False, **self.box(pane)})
        elif method == "surface.read_text":
            result["text"] = self.screen(pane)
        elif method == "system.tree":
            result = self.tree()
        return result

    def tree(self) -> State:
        """Return a `system.tree` with each pane's terminal name."""
        surfaces = [{"id": s, "tty": self.ttys.get(s)} for s in self.panes]
        return {"windows": [{"workspaces": [{"panes": [{"surfaces": surfaces}]}]}]}

    def last_typed(self, pane: Pane) -> str:
        """Return the text last typed into a pane, without its submit key."""
        return self.typed[pane.surface][-1].split("|", maxsplit=1)[0]

    def press(self, pane: Pane) -> None:
        """Count one Enter on a pane and play its script; the caller holds the lock."""
        index = self.keys[pane.surface]
        self.keys[pane.surface] = index + 1
        script = pane.enters[index] if index < len(pane.enters) else None
        if script is None or pane.surface in self.taken:
            return
        self.taken.add(pane.surface)
        length = len(self.last_typed(pane)) if script == TYPED else script
        self.emit(pane.surface, length)

    def box(self, pane: Pane) -> State:
        """Return the pane's box: before the typing, after it, or empty once taken."""
        if not self.typed[pane.surface]:
            return pane.before
        return {"state": "empty"} if pane.surface in self.taken else pane.after

    def screen(self, pane: Pane) -> str:
        """Return the pane's screen: the typed text in its prompt row until taken."""
        if pane.screen is not None:
            return pane.screen
        if not self.typed[pane.surface] or pane.surface in self.taken:
            return f"{RULE}\n{GLYPH}\n"
        return f"{RULE}\n{GLYPH}{self.last_typed(pane)}\n{RULE}\n"


@dataclass(frozen=True)
class Scenario:
    """One command and what must come of it."""

    name: str
    exit_code: int
    last_line: str
    argv: list[str]
    keys: list[int]
    panes: list[Pane]
    max_seconds: float
    typed: list[str | None]
    refuse_stream: bool = False


def foreground(name: str, surface: str, root: Path) -> tuple[int, int, str]:
    """Run `sleep` named `name` in the foreground of a new terminal, as a pane does.

    Returns its pid, the terminal's master descriptor and the terminal's name. macOS
    hides a system binary's environment, so the CLI finds this pane by the terminal
    name the fake app reports, as it does for a real shell pane.
    """
    link = root / name
    if not link.exists():
        link.symlink_to("/bin/sleep")
    pid, descriptor = pty.fork()
    if pid == 0:
        env = {"CMUX_SURFACE_ID": surface, "PATH": "/usr/bin:/bin"}
        # S606: the fake program must be this exact binary, with no shell between.
        os.execve(str(link), [str(link), "120"], env)  # noqa: S606
    time.sleep(0.2)
    ps = ["/bin/ps", "-o", "tty=", "-p", str(pid)]
    tty = subprocess.run(ps, capture_output=True, text=True, check=False).stdout
    return pid, descriptor, tty.strip()


def environment(app: FakeApp, home: Path) -> dict[str, str]:
    """Return the CLI's environment: a scratch home, no hook store, the fake socket."""
    env = {"HOME": str(home), "PATH": "/usr/bin:/bin", "TMPDIR": str(home)}
    env.update({"CMUX_SOCKET_PATH": app.path, "CMUX_WORKSPACE_ID": WORKSPACE})
    env.update({"CMUX_CLAUDE_HOOK_STATE_PATH": str(home / "none.json")})
    env.update({"CMUX_CLI_SENTRY_DISABLED": "1"})
    env["VMUX_CLAUDE_ACCOUNTS_DIR"] = str(home / "accounts")
    return env


def pane_problems(scenario: Scenario, app: FakeApp) -> list[str]:
    """Return what each pane got wrong: what was typed and how many Enter presses."""
    problems: list[str] = []
    wanted = zip(scenario.panes, scenario.keys, scenario.typed, strict=True)
    for pane, want_keys, want_typed in wanted:
        typed = app.typed[pane.surface]
        if (typed[0] if typed else None) != want_typed:
            problems.append(f"typed {typed!r}, want {want_typed!r}")
        if app.keys[pane.surface] != want_keys:
            problems.append(f"{app.keys[pane.surface]} Enter presses, want {want_keys}")
    return problems


def judge(
    scenario: Scenario,
    app: FakeApp,
    done: subprocess.CompletedProcess[str],
    took: float,
) -> list[str]:
    """Return what went wrong in one finished scenario."""
    lines = done.stdout.strip().splitlines()
    last = lines[-1] if lines else ""
    problems: list[str] = []
    if done.returncode != scenario.exit_code:
        tail = done.stderr.strip()[-300:]
        problems.append(f"exit {done.returncode}, want {scenario.exit_code}: {tail}")
    if not re.search(scenario.last_line, last):
        problems.append(f"last line {last!r} does not match {scenario.last_line!r}")
    problems += pane_problems(scenario, app)
    if took > scenario.max_seconds:
        problems.append(f"took {took:.1f} s, more than {scenario.max_seconds} s")
    return [f"{scenario.name}: {problem}" for problem in problems]


def expand(word: str, panes: list[Pane]) -> str:
    """Replace `@0`, `@1`, ... in a command word with the panes' ids."""
    for index, pane in enumerate(panes):
        word = word.replace(f"@{index}", pane.surface)
    return word


def run(cli: str, scenario: Scenario) -> list[str]:
    """Run one scenario against a fresh fake app and return what went wrong."""
    with tempfile.TemporaryDirectory(prefix="vmux-a2-") as folder:
        home = Path(folder)
        app = FakeApp(scenario.panes, home, refuse_stream=scenario.refuse_stream)
        app.start()
        programs: list[tuple[int, int]] = []
        for pane in scenario.panes:
            if pane.process:
                pid, descriptor, tty = foreground(pane.process, pane.surface, home)
                programs.append((pid, descriptor))
                app.ttys[pane.surface] = tty
        argv = [cli, "--socket", app.path]
        argv += [expand(word, scenario.panes) for word in scenario.argv]
        env = environment(app, home)
        began = time.monotonic()
        done = subprocess.run(
            argv, capture_output=True, text=True, env=env, timeout=90, check=False
        )
        took = time.monotonic() - began
        for pid, descriptor in programs:
            os.kill(pid, signal.SIGKILL)
            _ = os.waitpid(pid, 0)
            os.close(descriptor)
        app.stop()
    keys = [app.keys[pane.surface] for pane in scenario.panes]
    summary = f"exit {done.returncode}, keys {keys}, {took:.1f} s"
    sys.stdout.write(f"{scenario.name}: {summary}\n")
    return judge(scenario, app, done, took)


EMPTY: State = {"state": "empty", "agent": True}
DRAFT: State = {"state": "draft", "draft_length": 44, "agent": True}
UNKNOWN: State = {"state": "unknown", "agent": True}
DIALOG: State = {"state": "dialog", "agent": True}
NEW_CODEX: State = {"state": "empty", "agent": False}
CODEX_DRAFT: State = {"state": "draft", "draft_length": 44, "agent": False}
MENU: State = {"state": "draft", "draft_length": 326, "agent": False}
LINE = TEXT + "\\n"
APART = TEXT + "|"
OK_AT_ONCE = r"^OK \S+ submitted \(\d+\.\d s\)$"
OK_ONE_MORE = r"^OK \S+ submitted \(\d+\.\d s, 1 more Enter\)$"


def send(*words: str) -> list[str]:
    """Return a `send` command line for pane 0."""
    return ["send", "--surface", "@0", *words]


def fast_scenarios() -> list[Scenario]:
    """Return the scenarios of one pane where the agent takes the text."""
    six_rows = "\n Claude Code v2.1.327\n Opus 5.5\n\n"
    return [
        Scenario(
            name="Enter apart, taken at once",
            exit_code=0,
            last_line=OK_AT_ONCE,
            argv=send(LINE),
            keys=[1],
            panes=[Pane(after=DRAFT, before=EMPTY, enters=[TYPED])],
            max_seconds=4,
            typed=[APART],
        ),
        Scenario(
            name="Enter lost once, draft: pressed again",
            exit_code=0,
            last_line=OK_ONE_MORE,
            argv=send(LINE),
            keys=[2],
            panes=[Pane(after=DRAFT, before=EMPTY, enters=[None, TYPED])],
            max_seconds=6,
            typed=[APART],
        ),
        Scenario(
            name="6-row pane, box unknown: pressed again",
            exit_code=0,
            last_line=OK_ONE_MORE,
            argv=send(LINE),
            keys=[2],
            panes=[
                Pane(after=UNKNOWN, before=EMPTY, screen=six_rows, enters=[None, TYPED])
            ],
            max_seconds=6,
            typed=[APART],
        ),
        Scenario(
            name="PRECOND: live Codex unknown to the app",
            exit_code=0,
            last_line=OK_ONE_MORE,
            argv=send(LINE),
            keys=[2],
            panes=[
                Pane(
                    after=CODEX_DRAFT,
                    before=NEW_CODEX,
                    process="codex",
                    enters=[None, TYPED],
                )
            ],
            max_seconds=6,
            typed=[APART],
        ),
        Scenario(
            name="paste --submit: pasted, Enter apart, proven",
            exit_code=0,
            last_line=OK_AT_ONCE,
            argv=["paste", "--submit", "--surface", "@0", TEXT],
            keys=[1],
            panes=[Pane(after=DRAFT, before=EMPTY, enters=[TYPED])],
            max_seconds=4,
            typed=[TEXT + "|none"],
        ),
    ]


def length_scenarios() -> list[Scenario]:
    """Return the scenarios where the prompt's length differs from the text's."""
    return [
        Scenario(
            name="merged draft: warning, exit 0",
            exit_code=0,
            last_line=r"^OK \S+ submitted .*warning: the prompt held 100 more",
            argv=send(LINE),
            keys=[1],
            panes=[Pane(after=DRAFT, before=EMPTY, enters=[len(TEXT) + 100])],
            max_seconds=4,
            typed=[APART],
        ),
        Scenario(
            name="part lost: Error, exit 1",
            exit_code=1,
            last_line=r"^Error: \S+: submitted, but 34 of 44 characters did not reach",
            argv=send(LINE),
            keys=[1],
            panes=[Pane(after=DRAFT, before=EMPTY, enters=[10])],
            max_seconds=4,
            typed=[APART],
        ),
    ]


def guard_scenarios() -> list[Scenario]:
    """Return the scenarios that refuse, keep the old path, or cannot prove."""
    menu = f"{CODEX_GLYPH} 1. Update now (runs `sh -c ...`)\n  2. Skip\n"
    return [
        Scenario(
            name="Codex update menu: not typed over",
            exit_code=1,
            last_line=r"^Error: .*holds text someone is typing",
            argv=send(LINE),
            keys=[0],
            panes=[Pane(after=MENU, before=MENU, screen=menu, process="codex")],
            max_seconds=3,
            typed=[None],
        ),
        Scenario(
            name="shell in the foreground: typed as before",
            exit_code=0,
            # The old summary: the pane and the workspace (ids here: the fake gives no
            # refs), nothing after them. `send` types a `\n` as a Return (`\r`).
            last_line=r"^OK \S+ \S+$",
            argv=send(LINE),
            keys=[0],
            panes=[Pane(after=EMPTY, before=EMPTY, process="zsh")],
            max_seconds=3,
            typed=[TEXT + "\r|"],
        ),
        Scenario(
            name="a dialog: refused",
            exit_code=1,
            last_line=r"^Error: .*waiting on a question or dialog",
            argv=send(LINE),
            keys=[0],
            panes=[Pane(after=DIALOG, before=DIALOG)],
            max_seconds=3,
            typed=[None],
        ),
        Scenario(
            name="stream refused: UNVERIFIED, never OK",
            exit_code=0,
            last_line=r"^UNVERIFIED \S+: typed and Enter pressed",
            argv=send(LINE),
            keys=[1],
            panes=[Pane(after=DRAFT, before=EMPTY, enters=[TYPED])],
            max_seconds=6,
            typed=[APART],
            refuse_stream=True,
        ),
        Scenario(
            name="--no-wait: the old fast path",
            exit_code=0,
            last_line=r"unverified \(--no-wait\)$",
            argv=send("--no-wait", LINE),
            keys=[0],
            panes=[Pane(after=EMPTY, before=EMPTY)],
            max_seconds=3,
            typed=[TEXT + "\r|"],
        ),
        Scenario(
            name="slash command: install A's rule",
            exit_code=0,
            last_line=r"^OK \S+ sent \(box empty\)$",
            argv=send("/status\\n"),
            keys=[0],
            panes=[Pane(after=EMPTY, before=EMPTY)],
            max_seconds=3,
            typed=["/status\r|"],
        ),
    ]


def many_panes_scenario() -> Scenario:
    """Return `--to` over three panes, one of which never submits (30 s)."""
    return Scenario(
        name="--to over three panes: one never",
        exit_code=1,
        last_line=r"^Error: 1 of 3 sends failed: \S+$",
        argv=["send", "--to", "@0,@1,@2", LINE],
        keys=[1, 2, 9],
        panes=[
            Pane(after=DRAFT, before=EMPTY, enters=[TYPED]),
            Pane(after=DRAFT, before=EMPTY, enters=[None, TYPED]),
            Pane(after=UNKNOWN, before=EMPTY),
        ],
        max_seconds=36,
        typed=[APART, APART, APART],
    )


def main() -> int:
    """Run every scenario with the CLI named by CMUX_CLI_BIN; exit 1 on a problem."""
    cli = os.environ.get("CMUX_CLI_BIN", "")
    if not cli:
        _ = sys.stderr.write("set CMUX_CLI_BIN to the cmux binary to test\n")
        return 2
    every = [*fast_scenarios(), *length_scenarios(), *guard_scenarios()]
    every.append(many_panes_scenario())
    problems = [problem for scenario in every for problem in run(cli, scenario)]
    for problem in problems:
        _ = sys.stdout.write(f"FAIL {problem}\n")
    _ = sys.stdout.write("PASS\n" if not problems else f"{len(problems)} problems\n")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
