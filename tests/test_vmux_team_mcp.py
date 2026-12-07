#!/usr/bin/env python3
"""Exercise `cmux team mcp`: each team_* tool is its `cmux team` verb.

Unit 6 of the team design (seats/TEAM-DESIGN/DESIGN.md §1 MCP server, §4 row 6), on
fake app sockets. Proofs:
- schema golden: the server's tools/list equals the golden file below, and every
  descriptive text (instructions included) fits 3,500 UTF-8 bytes;
- each tool = its CLI verb: a call through the server and the same verb typed into the
  CLI, each on a twin team with its own fake app socket, give the same answer text, the
  same files in the team folder and the same app requests;
- team_wait returns on the event (a child leaves `working`), checks in at its timeout;
- a cancelled call stops its verb and gets no reply; end of input stops every verb.
The CLI is CMUX_CLI_BIN; stores point at temporary folders, no live pane is touched.
Cost: about 60 CLI processes (well under a second each) and waits of a few seconds:
about 20 s in all, CPU only (process and file work, nothing for a GPU).
Run: CMUX_CLI_BIN=<built cmux> python3 -B tests/test_vmux_team_mcp.py
"""

from __future__ import annotations

import os
import re
import sys
import json
import time
import select
import tempfile
import unittest
import threading
import subprocess

from pathlib import Path
from collections.abc import Mapping
from typing import cast, final, override

from test_vmux_team_commands import TEAM_TOML, FakeAppServer

HERE = Path(__file__).resolve().parent
GOLDEN = HERE / "fixtures" / "vmux_team_mcp_tools.json"
DESCRIPTION_BUDGET = 3_500
REPLY_WAIT_S = 30.0
SURFACE = "C69CEE0E-6FD0-43B9-BB2D-95537A12DDFD"
WORKSPACE = "4BD629BA-E63C-42B7-B557-8F13BFF09192"
MEANING = {1: "not done", 2: "refused, nothing written", 3: "check-in or deferred"}
STAMP = re.compile(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z|\b\d\d:\d\d:\d\dZ")
PLAN_FILE = re.compile(r"\S*vmux-team-mcp-\d+-[0-9A-Fa-f-]+/plan\.md")
# Each twin's files have their own inodes (snapshot and read-mark covers record them).
INODE = re.compile(r'"inode" ?: ?\d+')
# The scripts' checkpoint keeps the second of its last write (unit 2 exports it).
LAST_ATTEMPT = re.compile(r'"last_attempt" ?: ?\d+')
PLAN = "# Ship the team tools\n- [ ] build\n- [ ] check\n"
REFUSED = "[exit 2: refused, nothing written]"
Arguments = Mapping[str, object]


def measure(line: str) -> None:
    """Report one measured value on stderr (kept in the run's log)."""
    _ = sys.stderr.write(f"MEASURE {line}\n")


def status_rows(state: str) -> dict[str, object]:
    """Answer `system.agent_status` with the fake pane in `state`."""
    return {"surfaces": [{"surface_id": SURFACE, "state": state}]}


@final
class McpSession:
    """One `cmux team mcp` server on pipes: JSON-RPC lines in, replies by id out."""

    def __init__(self, command: list[str], environment: dict[str, str]) -> None:
        """Start the server and complete the initialize handshake."""
        self.process: subprocess.Popen[bytes] = subprocess.Popen(
            command,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            env=environment,
        )
        self.pending: bytes = b""
        self.replies: dict[object, dict[str, object]] = {}
        self.counter: int = 0
        params: dict[str, object] = {"protocolVersion": "2025-06-18"}
        hello = self.wait(self.request("initialize", params))
        assert hello is not None, "no answer to initialize"
        self.hello: dict[str, object] = hello
        self.send({"jsonrpc": "2.0", "method": "notifications/initialized"})

    def send(self, message: Arguments) -> None:
        """Write one message as one line."""
        assert self.process.stdin is not None
        _ = self.process.stdin.write(json.dumps(message).encode() + b"\n")
        self.process.stdin.flush()

    def request(self, method: str, params: Arguments | None = None) -> int:
        """Send a request and return its id."""
        self.counter += 1
        message: dict[str, object] = {"jsonrpc": "2.0", "id": self.counter}
        message["method"] = method
        if params is not None:
            message["params"] = params
        self.send(message)
        return self.counter

    def wait(
        self, wanted: int, limit: float = REPLY_WAIT_S
    ) -> dict[str, object] | None:
        """Read replies until id `wanted`; return None when none came in `limit` s."""
        assert self.process.stdout is not None
        descriptor = self.process.stdout.fileno()
        deadline = time.monotonic() + limit
        while wanted not in self.replies:
            left = deadline - time.monotonic()
            if left <= 0 or not select.select([descriptor], [], [], left)[0]:
                return None
            chunk = os.read(descriptor, 1 << 16)
            if not chunk:
                return None
            self.pending += chunk
            *lines, self.pending = self.pending.split(b"\n")
            for line in lines:
                reply = cast("dict[str, object]", json.loads(line))
                self.replies[reply.get("id")] = reply
        return self.replies.pop(wanted)

    def call(self, tool: str, arguments: Arguments) -> tuple[str, bool]:
        """Call a tool and return its text and whether it is an error result."""
        params: dict[str, object] = {"name": tool, "arguments": arguments}
        reply = self.wait(self.request("tools/call", params))
        assert reply is not None, f"{tool}: no reply"
        result = cast("dict[str, object]", reply["result"])
        content = cast("list[dict[str, str]]", result["content"])
        return content[0]["text"], bool(result["isError"])

    def children(self) -> list[int]:
        """Return the process ids of the server's running verbs."""
        found = subprocess.run(
            ["/usr/bin/pgrep", "-P", str(self.process.pid)],
            capture_output=True,
            text=True,
            check=False,
        )
        return [int(pid) for pid in found.stdout.split()]

    def close(self) -> int:
        """Close stdin (the client leaves) and return the server's exit status."""
        assert self.process.stdin is not None
        self.process.stdin.close()
        return self.process.wait(timeout=10)


@final
class Team:
    """A team folder with its team file, seat folders and its own fake app socket."""

    def __init__(self) -> None:
        """Make the folder, the team file and the socket."""
        self.root: Path = Path(tempfile.mkdtemp(prefix="vmcp-", dir="/tmp"))
        self.folder: Path = self.root / "team"
        for name in ("briefs", "state", "seats/A", "seats/B", "seats/LEAD-X"):
            (self.folder / name).mkdir(parents=True)
        self.config: Path = self.root / "team.toml"
        header = f'[team]\nfolder = "{self.folder}"\n'
        text = TEAM_TOML.replace("[team]\n", header)
        _ = self.config.write_text(text, encoding="utf-8")
        # Unit 2: team messages ride the app's journal; this fake stores each one.
        self.answers: dict[str, object] = {
            "agent.message.send": {"id": "m0001-0000", "state": "queued"},
            "agent.message.list": {"messages": []},
        }
        socket = str(self.root / "app.sock")
        self.server: FakeAppServer = FakeAppServer(socket, self.answers)
        self.thread: threading.Thread = threading.Thread(
            target=self.server.serve_forever
        )
        self.thread.start()
        # Texts that read the same on both twins (a typed run's own plan file).
        self.aliases: dict[str, str] = {}

    def close(self) -> None:
        """Stop the socket and remove the folder."""
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()
        _ = subprocess.run(["/bin/rm", "-rf", str(self.root)], check=False)

    def environment(self, seat: str) -> dict[str, str]:
        """Return a clean environment for `seat`, every store in the scratch folder."""
        keep = ("PATH", "HOME", "TMPDIR", "USER", "LANG")
        environment = {key: os.environ[key] for key in keep if key in os.environ}
        return environment | {
            "TEAM_SEAT": seat,
            "CMUX_CLI_SENTRY_DISABLED": "1",
            "VMUX_TEAMS_DIR": str(self.root / "teams"),
            "VMUX_CLAUDE_ACCOUNTS_DIR": str(self.root / "accounts"),
            "CMUX_CLAUDE_HOOK_STATE_PATH": str(self.root / "hooks.json"),
        }

    def command(self, verb: str) -> list[str]:
        """Return the CLI words up to the verb, with this team's socket and file."""
        cli = [os.environ["CMUX_CLI_BIN"], "--socket", str(self.root / "app.sock")]
        return [*cli, "team", verb, "--config", str(self.config)]

    def cli(
        self, *words: str, seat: str = "LEAD-X"
    ) -> subprocess.CompletedProcess[str]:
        """Run `cmux team <words>` as `seat`."""
        return subprocess.run(
            [*self.command(words[0]), *words[1:]],
            env=self.environment(seat),
            capture_output=True,
            text=True,
            timeout=60,
            check=False,
        )

    def session(self, seat: str = "LEAD-X") -> McpSession:
        """Start `cmux team mcp` as `seat`."""
        return McpSession(self.command("mcp"), self.environment(seat))

    def register(self, seat: str, parent: str) -> None:
        """Write an open registry line for a seat on the fake pane."""
        cells = ["2026-12-06T12:00:00Z", seat, "open", WORKSPACE, SURFACE]
        cells += ["surface:7", "-", "builder", "claude-opus-5-5", "1", "s-1", parent]
        with (self.folder / "state" / "seats.tsv").open("a", encoding="utf-8") as book:
            _ = book.write("\t".join(cells) + "\n")

    def normal(self, text: str) -> str:
        """Return `text` with times, this team's paths and plan files made generic."""
        for alias, generic in self.aliases.items():
            text = text.replace(alias, generic)
        for path in {str(self.root), str(self.root.resolve())}:
            text = text.replace(path, "ROOT")
        text = INODE.sub('"inode":N', PLAN_FILE.sub("PLANFILE", text))
        text = LAST_ATTEMPT.sub('"last_attempt":N', text)
        return STAMP.sub("T", text)

    def files(self) -> dict[str, str]:
        """Return every file of the team folder, normalized; the clock log left out."""
        found: dict[str, str] = {}
        for path in sorted(self.folder.rglob("*")):
            name = str(path.relative_to(self.folder))
            if path.is_file() and name != "state/clock.tsv":
                text = path.read_text(encoding="utf-8", errors="replace")
                found[name] = self.normal(text)
        return found

    def methods(self) -> list[str]:
        """Return the app methods asked so far, in order."""
        return [method for method, _ in self.server.requests]


def as_tool(done: subprocess.CompletedProcess[str]) -> tuple[str, bool]:
    """Return what the tool must answer for a typed run, and whether it is an error."""
    text = (done.stdout + done.stderr).strip()
    if done.returncode != 0:
        meaning = MEANING.get(done.returncode, "failed")
        text += ("\n" if text else "") + f"[exit {done.returncode}: {meaning}]"
    return text or "done", done.returncode not in {0, 3}


def settled(served: Team, typed: Team) -> bool:
    """Tell whether both team folders hold the same files within 10 s.

    A ledger event wakes the next seat with a detached `cmux team deliver` that writes
    the wake log later, on each twin at its own pace: only the settled state compares.
    """
    deadline = time.monotonic() + 10
    while served.files() != typed.files():
        if time.monotonic() > deadline:
            return False
        time.sleep(0.1)
    return True


def gone(pids: list[int]) -> bool:
    """Tell whether every process in `pids` ended within 3 s."""
    deadline = time.monotonic() + 3
    while time.monotonic() < deadline:
        alive = [pid for pid in pids if alive_pid(pid)]
        if not alive:
            return True
        time.sleep(0.05)
    return False


def alive_pid(pid: int) -> bool:
    """Tell whether process `pid` still exists."""
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


def running(session: McpSession) -> list[int]:
    """Return the server's verbs once one runs (waits at most 5 s)."""
    deadline = time.monotonic() + 5
    while not (verbs := session.children()) and time.monotonic() < deadline:
        time.sleep(0.05)
    assert verbs, "no verb started"
    return verbs


@final
class TeamMCPTest(unittest.TestCase):
    """The team tools against twin teams: one called through the server, one typed."""

    def __init__(self, method: str = "runTest") -> None:
        """Declare the fixture; setUp fills it."""
        super().__init__(method)
        self.teams: list[Team] = []

    @override
    def setUp(self) -> None:
        """Make the twin teams: [0] for the server, [1] for the typed verbs."""
        self.teams = [Team(), Team()]

    @override
    def tearDown(self) -> None:
        """Stop both sockets and remove both folders."""
        for team in self.teams:
            team.close()

    def same(
        self, tool: str, arguments: Arguments, words: list[str], seat: str = "LEAD-X"
    ) -> str:
        """Assert the tool and the typed verb answer and write the same; return text."""
        served, typed = self.teams
        session = served.session(seat)
        try:
            text, is_error = session.call(tool, arguments)
        finally:
            _ = session.close()
        want_text, want_error = as_tool(typed.cli(*words, seat=seat))
        assert served.normal(text) == typed.normal(want_text), (text, want_text)
        assert is_error == want_error, (tool, text)
        assert settled(served, typed), tool
        return text

    def both(self, *words: str, seat: str = "LEAD-X") -> None:
        """Run the same typed verb on both teams (a shared starting state)."""
        for team in self.teams:
            done = team.cli(*words, seat=seat)
            assert done.returncode == 0, done.stdout + done.stderr

    def test_schema_golden_and_budget(self):
        """tools/list is the golden file; every descriptive text fits the budget."""
        session = self.teams[0].session()
        try:
            listed = session.wait(session.request("tools/list"))
            ping = session.wait(session.request("ping"))
        finally:
            _ = session.close()
        assert listed is not None
        assert ping == {"jsonrpc": "2.0", "id": 3, "result": {}}
        result = cast("dict[str, object]", session.hello["result"])
        assert result["protocolVersion"] == "2025-06-18"
        listing = cast("dict[str, object]", listed["result"])
        tools = cast("list[dict[str, object]]", listing["tools"])
        golden = cast("object", json.loads(GOLDEN.read_text(encoding="utf-8")))
        assert tools == golden, json.dumps(tools)
        texts = [str(result["instructions"])]
        for tool in tools:
            texts.append(str(tool["description"]))
            schema = cast(
                "dict[str, dict[str, dict[str, object]]]", tool["inputSchema"]
            )
            fields = schema["properties"].values()
            texts += [str(field.get("description", "")) for field in fields]
        spent = sum(len(text.encode()) for text in texts)
        size = len(json.dumps(tools))
        measure(f"descriptions {spent} of {DESCRIPTION_BUDGET} B; tools/list {size} B")
        assert spent <= DESCRIPTION_BUDGET

    def test_plan_is_the_plan_verb(self):
        """team_plan reads, replaces (lead only) and ticks as `cmux team plan`."""
        typed = self.teams[1]
        plan_file = typed.root / "plan.md"
        _ = plan_file.write_text(PLAN, encoding="utf-8")
        typed.aliases[str(plan_file)] = "PLANFILE"
        set_words = ["plan", "set", str(plan_file)]
        text = self.same("team_plan", {"text": PLAN}, set_words)
        assert text.startswith("PLAN Ship the team tools (step 1 of 2: build)"), text
        _ = self.same("team_plan", {}, ["plan"])
        _ = self.same("team_plan", {"step": 1}, ["plan", "step", "1"])
        refused = self.same("team_plan", {"text": PLAN}, set_words, seat="A")
        assert "only the lead LEAD-X replaces the plan" in refused, refused

    def test_task_is_one_ledger_line(self):
        """team_task add, start and a refused stage are the `ledger` lines typed."""
        note = "builder=A checkers=LEAD-X lander=- write the docs"
        add = {"action": "add", "unit": "u1", "owner": "A", "note": "write the docs"}
        spec = ["ledger", "u1", "spec", "-", "-", note]
        text = self.same("team_task", add, spec)
        assert text.startswith("LOGGED u1 spec -"), text
        start = {"action": "start", "unit": "u1"}
        words = ["ledger", "u1", "start", "-", "-"]
        _ = self.same("team_task", start, words, seat="A")
        proof = "seats/A/REPORT.md"
        stage = {"action": "stage", "unit": "u1", "proof": proof}
        words = ["ledger", "u1", "staged", "-", proof]
        refused = self.same("team_task", stage, words, seat="A")
        assert refused.endswith(REFUSED), refused

    def test_send_and_ask_are_their_verbs(self):
        """team_send with no kind, a note and an ask answer and write as their verbs."""
        note = "builder=B checkers=LEAD-X lander=- setup"
        self.both("ledger", "u0", "spec", "-", "-", note)
        self.seat_rows(("LEAD-X", "-"), ("A", "LEAD-X"))
        sent = {"to": "A", "text": "hello"}
        said = self.same("team_send", sent, ["send", "A", "hello"])
        assert "SENT A: message m0001-00 queued (order" in said, said
        assert self.teams[0].methods() == self.teams[1].methods()
        noted = {"to": "A", "text": "fyi", "kind": "note"}
        said = self.same("team_send", noted, ["send", "A", "fyi", "--kind", "note"])
        assert "SENT A: message m0001-00 queued (note)" in said, said
        ask = {"to": "lead", "text": "which?", "kind": "ask"}
        asked = self.same("team_send", ask, ["ask", "which?"], seat="A")
        assert "ASKED LEAD-X: message m0001-00 queued (ask)" in asked, asked

    def test_open_refusals_are_the_open_verb(self):
        """team_open refuses as `open` does: a missing brief, for each kind (unit 8)."""
        brief = {"name": "HELPER-1", "brief": "missing.md"}
        words = ["open", "HELPER-1", "--brief", "missing.md", "--kind"]
        missing = self.same("team_open", brief, [*words, "claude"])
        assert missing.endswith(REFUSED), missing
        codex = brief | {"kind": "codex"}
        kind = self.same("team_open", codex, [*words, "codex"])
        assert kind.endswith(REFUSED), kind
        assert "missing.md first" in kind, kind

    def test_stop_order_is_sent_with_its_kind(self):
        """A STOP keeps its kind on `send --kind stop` (unit 2): never a plain note."""
        self.seat_rows(("A", "LEAD-X"))
        stop = {"to": "A", "text": "halt", "kind": "stop"}
        said = self.same("team_send", stop, ["send", "A", "halt", "--kind", "stop"])
        assert "SENT A: message m0001-00 queued (stop" in said, said
        asked = cast(
            "list[tuple[str, dict[str, object]]]", self.teams[0].server.requests
        )
        sends = [params for method, params in asked if method == "agent.message.send"]
        assert [(p["kind"], p["body"]) for p in sends] == [("stop", "halt")], sends

    def seat_rows(self, *seats: tuple[str, str]) -> None:
        """Write an open registry row (seat, parent) on a fake pane in both twins."""
        for index, (seat, parent) in enumerate(seats):
            surface = f"0A0A0A0A-1111-4111-8111-{index:012d}"
            cells = ["2026-12-06T12:00:00Z", seat, "open", "W", surface, "surface:7"]
            cells += ["-", "builder", "m", "1", "s-1", parent, "claude", "-"]
            for team in self.teams:
                registry = team.folder / "state" / "seats.tsv"
                with registry.open("a", encoding="utf-8") as book:
                    _ = book.write("\t".join(cells) + "\n")

    def test_status_ack_and_close_are_their_verbs(self):
        """team_status with an ack runs `ack` then `status`; team_close is `close`."""
        served, typed = self.teams
        for team in self.teams:
            team.register("A", "-")
        session = served.session()
        try:
            text, is_error = session.call("team_status", {"ack": ["k1"]})
        finally:
            _ = session.close()
        parts = [as_tool(typed.cli("ack", "k1")), as_tool(typed.cli("status"))]
        want = "\n".join(part for part, _ in parts)
        assert served.normal(text) == typed.normal(want), text
        assert is_error == any(error for _, error in parts)
        closed = self.same("team_close", {"name": "A"}, ["close", "A"])
        assert closed.endswith(REFUSED), closed

    def test_wait_returns_on_the_event_and_checks_in(self):
        """team_wait answers NEWS once a child leaves `working`; CHECK-IN at timeout."""
        served = self.teams[0]
        for team in self.teams:
            team.register("A", "LEAD-X")
            team.answers["system.agent_status"] = status_rows("working")
        check = {"on": "all", "timeout_s": 2}
        words = ["wait", "--children", "all", "--timeout", "2"]
        checked = self.same("team_wait", check, words)
        assert (
            checked == "CHECK-IN after 2 s: A working\n[exit 3: check-in or deferred]"
        )
        session = served.session()
        wait: dict[str, object] = {"name": "team_wait", "arguments": {"timeout_s": 60}}
        try:
            asked = session.request("tools/call", wait)
            time.sleep(1.5)
            began = time.monotonic()
            served.answers["system.agent_status"] = status_rows("done")
            reply = session.wait(asked, limit=10)
            took = time.monotonic() - began
        finally:
            _ = session.close()
        assert reply is not None, "no reply after the event"
        result = cast("dict[str, list[dict[str, str]]]", reply["result"])
        measure(
            f"team_wait answered {took:.2f} s after the event (1 app read a second)"
        )
        assert result["content"][0]["text"] == "NEWS A done", result
        assert took < 3.0, took

    def test_cancel_stops_the_verb_and_end_of_input_stops_all(self):
        """A cancelled wait ends its verb unanswered; closing stdin ends the rest."""
        team = self.teams[0]
        team.register("A", "LEAD-X")
        team.answers["system.agent_status"] = status_rows("working")
        session = team.session()
        wait: dict[str, object] = {"name": "team_wait", "arguments": {}}
        asked = session.request("tools/call", wait)
        verbs = running(session)
        cancel: dict[str, object] = {"requestId": asked}
        session.send(
            {"jsonrpc": "2.0", "method": "notifications/cancelled", "params": cancel}
        )
        pong = session.wait(session.request("ping"))
        assert pong is not None
        assert pong.get("result") == {}
        assert gone(verbs), verbs
        assert session.wait(asked, limit=1.5) is None, "a cancelled call was answered"
        _ = session.request("tools/call", wait)
        verbs = running(session)
        began = time.monotonic()
        assert session.close() == 0
        measure(f"end of input: server gone in {time.monotonic() - began:.2f} s")
        assert gone(verbs), verbs


if __name__ == "__main__":
    _ = unittest.main()
