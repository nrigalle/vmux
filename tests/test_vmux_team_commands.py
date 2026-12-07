#!/usr/bin/env python3
"""Exercise `cmux team open|send|ledger|idle|close` on a private fake app socket.

Each test is a counter-example or a proof that one command does what it says and writes
nothing when it refuses. The CLI is CMUX_CLI_BIN; the hook store, team store and account
pool point at empty temporary folders, so no live session or pane is ever touched. Tests
named after TEAM-REVIEW's findings use the reviewer's own inputs
(seats/TEAM-REVIEW/tools/test_review_counterexamples.py at 613085cc945).
Cost: one CLI process per step (well under a second each); the wake test waits at most
WAKE_WAIT_S for the detached wake's log line; the parallel test starts PARALLEL CLIs at
once; the wait and clock tests sleep a few seconds by design.
"""

from __future__ import annotations

import os
import sys
import json
import time
import fcntl
import tempfile
import unittest
import threading
import subprocess
import socketserver

from pathlib import Path
from typing import cast, final, override
from concurrent.futures import ThreadPoolExecutor

# A fake agent process: starts its child with the given pane id, returns its exit code.
FAKE_AGENT = (
    "import os, subprocess, sys\n"
    "os.environ['CMUX_SURFACE_ID'] = sys.argv[1]\n"
    "sys.exit(subprocess.call(sys.argv[2:]))\n"
)
PYTHON: str = sys.executable
WAKE_WAIT_S = 15.0
PARALLEL = 40
BODY = "x" * 200
WAIT_LIMIT_S = 4
SURFACE = "C69CEE0E-6FD0-43B9-BB2D-95537A12DDFD"
WORKSPACE = "4BD629BA-E63C-42B7-B557-8F13BFF09192"
CHILD_A = "0A0A0A0A-1111-4111-8111-111111111111"
CHILD_B = "0B0B0B0B-2222-4222-8222-222222222222"
CHILD_C = "0C0C0C0C-3333-4333-8333-333333333333"
SCRIPT_KEYS = {"failures", "last_attempt", "last_blocker", "attempt", "confirmed"}
TEAM_TOML = """[team]
name = "Test team"
lead = "LEAD-X"
[models]
builder = "claude claude-opus-5-5"
helper = "codex gpt-6"
gemini = "agy gemini-4-neon-low"
[accounts]
full_use = 0.95
[watch]
open_floor_percent = 0
"""


def caller_tty() -> str:
    """Name the terminal of the nearest ancestor that has one, as the CLI finds it."""
    pid = os.getpid()
    while pid > 1:
        ps = ["/bin/ps", "-o", "ppid=,tty=", "-p", str(pid)]
        cells = subprocess.run(ps, capture_output=True, text=True, check=False).stdout
        words = cells.split()
        if len(words) != 2:
            return ""
        if words[1] not in {"??", "-"}:
            return words[1]
        pid = int(words[0])
    return ""


@final
class FakeAppServer(socketserver.ThreadingUnixStreamServer):
    """A Unix socket that answers v2 requests from a table and records every method."""

    daemon_threads: bool = True

    def __init__(self, path: str, answers: dict[str, object]) -> None:
        """Bind the socket; `answers` maps a method to its result, None for an error."""
        super().__init__(path, FakeAppHandler)
        self.answers: dict[str, object] = answers
        self.requests: list[tuple[str, dict[str, object]]] = []
        # The fake agent's transcript: each pasted text lands there, as on a submit.
        self.transcript: Path | None = None


class FakeAppHandler(socketserver.StreamRequestHandler):
    """One CLI connection: a JSON request a line, a JSON reply a line."""

    @override
    def handle(self) -> None:
        """Reply to each line; a non-JSON line (a handshake) gets OK."""
        app = cast("FakeAppServer", self.server)
        for raw in self.rfile:
            if not raw.startswith(b"{"):
                _ = self.wfile.write(b"OK\n")
                continue
            request = cast("dict[str, object]", json.loads(raw))
            method = str(request["method"])
            params = cast("dict[str, object]", request.get("params") or {})
            app.requests.append((method, params))
            if method == "terminal.paste" and app.transcript is not None:
                stamp = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime())
                message = {"role": "user", "content": params["text"]}
                record = {"type": "user", "message": message, "timestamp": stamp}
                with app.transcript.open("a", encoding="utf-8") as transcript:
                    _ = transcript.write(json.dumps(record) + "\n")
            result = app.answers.get(method, {})
            reply: dict[str, object] = {"id": request["id"], "ok": result is not None}
            if result is None:
                reply["error"] = {"code": "not_found", "message": f"{method} refused"}
            else:
                reply["result"] = result
            _ = self.wfile.write(json.dumps(reply).encode() + b"\n")


@final
class TeamCommandsTest(unittest.TestCase):
    """The team verbs against a fake app, a temporary team folder and empty stores."""

    def __init__(self, method: str = "runTest") -> None:
        """Declare the fixture; setUp fills it for each test."""
        super().__init__(method)
        self.tmp: Path = Path()
        self.team: Path = Path()
        self.config: Path = Path()
        self.answers: dict[str, object] = {}
        self.server: FakeAppServer | None = None
        self.thread: threading.Thread | None = None

    @override
    def setUp(self) -> None:
        """Make the team folder, the isolated stores and the fake app socket."""
        self.tmp = Path(tempfile.mkdtemp(prefix="vteam-", dir="/tmp"))
        self.team = self.tmp / "team"
        for folder in (
            "briefs",
            "state",
            "seats/A",
            "seats/B",
            "seats/LEAD-X",
            "seats/O",
        ):
            (self.team / folder).mkdir(parents=True)
        # The team file lives outside the team folder: a --folder run then has none.
        self.config = self.tmp / "team.toml"
        folder = f'[team]\nfolder = "{self.team}"\n'
        _ = self.config.write_text(
            TEAM_TOML.replace("[team]\n", folder), encoding="utf-8"
        )
        # Unit 2: team messages ride the app's journal; this fake stores each one.
        self.answers = {
            "agent.message.send": {"id": "m0001-0000", "state": "queued"},
            "agent.message.list": {"messages": []},
        }
        self.server = FakeAppServer(str(self.tmp / "app.sock"), self.answers)
        self.thread = threading.Thread(target=self.server.serve_forever)
        self.thread.start()

    @override
    def tearDown(self) -> None:
        """Stop the fake app and remove the temporary folder."""
        if self.server is not None:
            self.server.shutdown()
            self.server.server_close()
        if self.thread is not None:
            self.thread.join()
        _ = subprocess.run(["/bin/rm", "-rf", str(self.tmp)], check=False)

    def cli(
        self,
        *words: str,
        seat: str = "A",
        config: bool = True,
        cwd: Path | None = None,
        extra: dict[str, str] | None = None,
        agents: tuple[str, ...] = (),
    ) -> subprocess.CompletedProcess[str]:
        """Run the CLI on the fake socket, with the team file or none, empty stores.

        `agents` puts fake agent processes between this test (the app: it serves the
        socket) and the CLI, outermost first, each started with that pane id in its own
        environment, as Vmux starts a pane's agent; the CLI itself gets the last one,
        unless `extra` forges another.
        """
        keep = ("PATH", "HOME", "TMPDIR", "USER", "LANG")
        environment = {key: os.environ[key] for key in keep if key in os.environ}
        environment |= extra or {}
        environment |= {
            "TEAM_SEAT": seat,
            "CMUX_CLI_SENTRY_DISABLED": "1",
            "VMUX_TEAMS_DIR": str(self.tmp / "teams"),
            "VMUX_CLAUDE_ACCOUNTS_DIR": str(self.tmp / "accounts"),
            "CMUX_CLAUDE_HOOK_STATE_PATH": str(self.tmp / "hooks.json"),
        }
        team = (
            ["--config", str(self.config)] if config else ["--folder", str(self.team)]
        )
        command = [os.environ["CMUX_CLI_BIN"], "--socket", str(self.tmp / "app.sock")]
        command = [*command, "team", words[0], *team, *words[1:]]
        if agents:
            # Agent k starts its child with the next pane id; the last one starts
            # the CLI with the CLI's own id (a forged one, if any). Innermost first.
            own_id = environment.get("CMUX_SURFACE_ID", agents[-1])
            for child_id in reversed([*agents[1:], own_id]):
                command = [PYTHON, "-I", "-c", FAKE_AGENT, child_id, *command]
            environment["CMUX_SURFACE_ID"] = agents[0]
        return subprocess.run(
            command,
            env=environment,
            cwd=cwd,
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )

    def requests(self) -> list[tuple[str, dict[str, object]]]:
        """List the requests the CLI sent the fake app, in order."""
        return list(self.server.requests) if self.server else []

    def methods(self) -> list[str]:
        """List the methods the CLI asked the fake app, in order."""
        requests = self.server.requests if self.server else []
        return [method for method, _ in requests]

    def spec(self) -> None:
        """Open unit u1 as the lead: built by A, checked by B, landed by nobody."""
        note = "builder=A checkers=B lander=- r"
        opened = self.cli("ledger", "u1", "spec", "-", "-", note, seat="LEAD-X")
        assert opened.returncode == 0, opened.stderr

    def register(self, seat: str, parent: str = "-", surface: str = SURFACE) -> None:
        """Write an open registry line for a seat on a fake pane."""
        cells = ["2026-12-06T12:00:00Z", seat, "open", WORKSPACE, surface]
        cells += ["surface:7", "-", "builder", "claude-opus-5-5", "1", "s-1", parent]
        with (self.team / "state" / "seats.tsv").open("a", encoding="utf-8") as book:
            _ = book.write("\t".join(cells) + "\n")

    def panes(
        self, *panes: tuple[str, str], on_terminal: tuple[int, ...] = (0,)
    ) -> None:
        """Answer system.tree with (surface, title) panes.

        The panes at the `on_terminal` indexes get this test's terminal (the first
        one by default, the caller's); `()` gives none, as for respawned panes.
        """
        tty = caller_tty() if on_terminal else ""
        assert tty or not on_terminal, "no terminal above this test to name"
        rows = [
            {
                "id": surface,
                "ref": f"surface:{index}",
                "title": title,
                "tty": tty if index in on_terminal else "",
            }
            for index, (surface, title) in enumerate(panes)
        ]
        workspace = {"id": WORKSPACE, "panes": [{"surfaces": rows}]}
        self.answers["system.tree"] = {"windows": [{"workspaces": [workspace]}]}

    def checkpoint(self, seat: str) -> dict[str, object]:
        """Read the seat's checkpoint (the team scripts' format), {} when none."""
        path = self.team / "state" / "ping-locks" / f"{seat}.json"
        return (
            cast("dict[str, object]", json.loads(path.read_text()))
            if path.exists()
            else {}
        )

    def mark_read(self, seat: str) -> None:
        """Mark a mailbox read as scripts/mark_read.sh does, under the seat lock."""
        locks = self.team / "state" / "ping-locks"
        locks.mkdir(parents=True, exist_ok=True)
        (self.team / "state" / "read-mark").mkdir(parents=True, exist_ok=True)
        box = self.team / "seats" / seat / "MAILBOX.md"
        with (locks / seat).open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            lines = box.read_text().count("\n")
            stat = box.stat()
            confirmed = {"lines": lines, "inode": stat.st_ino, "device": stat.st_dev}
            confirmed["offset"] = stat.st_size
            data = {"failures": 0, "attempt": None, "confirmed": confirmed}
            _ = (locks / f"{seat}.json").write_text(json.dumps(data))
            _ = (self.team / "state" / "read-mark" / seat).write_text(f"{lines}\n")

    def ledger(self) -> str:
        """Read the team's ledger text."""
        path = self.team / "state" / "ledger.tsv"
        return path.read_text(encoding="utf-8") if path.exists() else ""

    def test_ledger_refuses_by_name_and_writes_nothing(self):
        """A malformed event is refused by the rule's words, exit 2, nothing written."""
        self.spec()
        before = self.ledger()
        bad = self.cli("ledger", "u1", "staged", "-", "-", "no hash")
        assert bad.returncode == 2
        assert "staged needs the exact hash" in bad.stderr
        assert self.ledger() == before
        other = self.cli("ledger", "u1", "start", seat="B")
        assert other.returncode == 2
        assert "is built by A, not B" in other.stderr
        assert self.ledger() == before

    def test_ledger_event_mails_and_wakes_the_next_seat(self):
        """A staged hash tells the checker; a seat with no pane gets it in its mailbox."""
        self.spec()
        mailbox = self.team / "seats" / "A" / "MAILBOX.md"
        assert "LEDGER unit u1 is opened for you by LEAD-X" in mailbox.read_text()
        proof = "seats/A/MAILBOX.md"
        staged = self.cli("ledger", "u1", "staged", "abc1234", proof, "done")
        assert staged.returncode == 0, staged.stderr
        # B has no open pane in the registry: the journal cannot address it, so the
        # line waits in its mailbox for the scripts, and the output says so.
        assert (
            "told: B (mailbox only: B is not an open seat of this team)"
            in staged.stdout
        )
        rows = [row.split("\t") for row in self.ledger().splitlines()]
        assert [row[3] for row in rows] == ["spec", "staged"]
        note = (self.team / "seats" / "B" / "MAILBOX.md").read_text()
        assert "unit u1 is staged at abc1234 by A" in note
        log = self.read(self.team / "state" / "team-wakes.log")
        assert "MAILBOX ONLY B: B is not an open seat of this team" in log
        assert "terminal.paste" not in self.methods()

    def test_ledger_refuses_a_proof_path_that_does_not_exist(self):
        """A proof that names no file is refused before anything is written."""
        self.spec()
        before = self.ledger()
        staged = self.cli("ledger", "u1", "staged", "abc1234", "nowhere.md:3", "x")
        assert staged.returncode == 2
        assert "proof path 'nowhere.md:3' does not exist" in staged.stderr
        assert self.ledger() == before

    def test_send_to_a_pane_without_an_agent_is_held(self):
        """No agent in the pane: the send is queued in the journal; the nudge types nothing."""
        self.register("A")
        self.answers["surface.input_state"] = {
            "surface_id": SURFACE,
            "agent": False,
            "state": "unknown",
        }
        sent = self.cli("send", "A", "hello there")
        assert sent.returncode == 0, sent.stdout + sent.stderr
        assert "SENT A: message m0001-00 queued" in sent.stdout
        queued = {
            "id": "m0001-0000",
            "recipient_surface_id": SURFACE,
            "state": "queued",
        }
        self.answers["agent.message.list"] = {"messages": [queued]}
        held = self.cli("deliver", "A")
        assert held.returncode == 0, held.stdout + held.stderr
        assert (
            "HELD A: no agent runs in its pane surface:7; nothing typed" in held.stdout
        )
        assert "terminal.paste" not in self.methods()
        mailbox = (self.team / "seats" / "A" / "MAILBOX.md").read_text()
        assert mailbox.endswith(" from A | hello there | -\n")

    def test_send_to_an_unknown_seat_is_unsubmitted(self):
        """A seat missing from the registry is UNSUBMITTED; nothing is stored or exported."""
        sent = self.cli("send", "B", "hello")
        assert sent.returncode == 1
        assert (
            "UNSUBMITTED B: B is not an open seat of this team; nothing sent"
            in sent.stdout
        )
        assert "agent.message.send" not in self.methods()
        assert not (self.team / "seats" / "B" / "MAILBOX.md").exists()
        nobody = self.cli("send", "ZED", "hello")
        assert "UNSUBMITTED ZED: no seat folder" in nobody.stdout
        assert not (self.team / "seats" / "ZED").exists()

    def test_delivered_lines_are_never_typed_again(self):
        """Deliver is the nudge: with nothing queued in the journal, nothing is typed.

        Mailbox lines are an export; the journal state is the one read mark (unit 2).
        """
        self.register("A")
        box = self.team / "seats" / "A"
        _ = (box / "MAILBOX.md").write_text("one\ntwo\n", encoding="utf-8")
        again = self.cli("deliver", "A")
        assert again.returncode == 0, again.stdout + again.stderr
        assert "NOTHING NEW A: no message waits for it in the journal" in again.stdout
        assert self.methods() == ["agent.message.list"]

    def test_defaults_without_a_team_file(self):
        """No team file, no lead: the opener lands its unit and answers questions."""
        opened = self.cli(
            "ledger",
            "u9",
            "spec",
            "-",
            "-",
            "builder=A checkers=- x",
            seat="O",
            config=False,
        )
        assert opened.returncode == 0, opened.stderr
        report = self.team / "seats" / "A" / "REPORT.md"
        _ = report.write_text("PROVED\n- done\n", encoding="utf-8")
        proof = "seats/A/REPORT.md"
        staged = self.cli(
            "ledger", "u9", "staged", "abc1234", proof, seat="A", config=False
        )
        assert staged.returncode == 0, staged.stderr
        assert "told: O" in staged.stdout
        assert "land it" in (self.team / "seats" / "O" / "MAILBOX.md").read_text()
        decided = self.cli(
            "ledger", "u9", "decided", "-", "-", "ok", seat="B", config=False
        )
        assert decided.returncode == 2

    def test_idle_names_silent_idle_and_gone_seats(self):
        """No transcript while working is silent, an owed unit idle, no pane gone."""
        for seat in ("A", "B", "LEAD-X"):
            self.register(seat)
        rows = [{"surface_id": SURFACE, "state": "working"}]
        self.answers["system.agent_status"] = {"surfaces": rows}
        idle = self.cli("idle", "--minutes", "1")
        assert idle.returncode == 0, idle.stderr
        lines = {
            row.split("\t")[0]: row.split("\t")[2] for row in idle.stdout.splitlines()
        }
        assert lines == {"A": "silent", "B": "silent", "LEAD-X": "silent"}
        rows[0]["state"] = "done"
        self.spec()
        again = self.cli("idle")
        verdicts = {
            row.split("\t")[0]: row.split("\t")[2] for row in again.stdout.splitlines()
        }
        assert verdicts == {"A": "idle", "B": "free", "LEAD-X": "free"}
        self.answers["system.agent_status"] = {"surfaces": []}
        gone = self.cli("idle")
        assert {row.split("\t")[2] for row in gone.stdout.splitlines()} == {"stopped"}

    def test_close_needs_a_fresh_handover_and_no_open_unit(self):
        """Close is refused with no handover or an open unit, then closes the pane."""
        self.register("A")
        refused = self.cli("close", "A")
        assert refused.returncode == 2
        assert "HANDOFF.md is missing or empty" in refused.stderr
        self.spec()
        _ = (self.team / "seats" / "A" / "HANDOVER.md").write_text(
            "state", encoding="utf-8"
        )
        held = self.cli("close", "A")
        assert held.returncode == 2
        assert "unit u1 is open (spec, waits on A)" in held.stderr
        assert "surface.close" not in self.methods()
        dropped = self.cli(
            "ledger", "u1", "dropped", "-", "-", "not needed", seat="LEAD-X"
        )
        assert dropped.returncode == 0, dropped.stderr
        # Unit 2: the guard reads the journal; the exported mailbox lines are covered.
        queued = {
            "id": "m0001-0000",
            "recipient_surface_id": SURFACE,
            "state": "queued",
        }
        queued["team"] = str(self.team)
        self.answers["agent.message.list"] = {"messages": [queued]}
        unread = self.cli("close", "A")
        assert unread.returncode == 2
        assert "1 team message(s) to it not read yet (first m0001-00" in unread.stderr
        self.answers["agent.message.list"] = {"messages": []}
        closed = self.cli("close", "A")
        assert closed.returncode == 0, closed.stderr
        closes = [sent for method, sent in self.requests() if method == "surface.close"]
        assert len(closes) == 1
        assert closes[0]["force"] is True
        registry = (self.team / "state" / "seats.tsv").read_text()
        assert registry.splitlines()[-1].split("\t")[2] == "close"
        assert self.cli("close", "A").returncode == 2

    def test_folder_option_ignores_the_current_folders_team_file(self):
        """With --folder, a team.toml in the current folder is not read."""
        elsewhere = self.tmp / "elsewhere"
        elsewhere.mkdir()
        _ = (elsewhere / "team.toml").write_text(TEAM_TOML, encoding="utf-8")
        note = "builder=A checkers=- x"
        opened = self.cli(
            "ledger",
            "u9",
            "spec",
            "-",
            "-",
            note,
            seat="O",
            config=False,
            cwd=elsewhere,
        )
        assert opened.returncode == 0, opened.stderr
        report = self.team / "seats" / "A" / "REPORT.md"
        _ = report.write_text("PROVED\n- done\n", encoding="utf-8")
        proof = "seats/A/REPORT.md"
        staged = self.cli(
            "ledger", "u9", "staged", "abc1234", proof, config=False, cwd=elsewhere
        )
        assert "told: O" in staged.stdout, staged.stdout + staged.stderr

    def test_ls_gives_one_record_per_seat_with_nulls(self):
        """`ls --json`: state, since, classifiedBy, parent, unit; null when unknown."""
        self.register("A", parent="LEAD-X")
        self.register("B")
        rows = [{"surface_id": SURFACE, "state": "done", "source": "hook"}]
        self.answers["system.agent_status"] = {"surfaces": rows}
        listed = self.cli("ls", "--json")
        assert listed.returncode == 0, listed.stderr
        records = cast("list[dict[str, object]]", json.loads(listed.stdout))
        assert [record["seat"] for record in records] == ["A", "B"]
        first = records[0]
        assert (first["state"], first["classifiedBy"], first["parent"]) == (
            "free",
            "hook",
            "LEAD-X",
        )
        assert (first["since"], first["unit"]) == (None, None)
        assert records[1]["parent"] is None

    def test_close_is_refused_on_another_lineage(self):
        """Gate G3: a seat closes only the panes it opened; refusal logged."""
        self.register("A", parent="LEAD-X")
        _ = (self.team / "seats" / "A" / "HANDOVER.md").write_text(
            "x", encoding="utf-8"
        )
        self.panes((CHILD_B, "B"))
        refused = self.cli("close", "A", seat="B")
        assert refused.returncode == 2
        refusal = "A was opened by LEAD-X, not by B: only LEAD-X's pane closes it"
        assert refusal in refused.stderr
        assert "surface.close" not in self.methods()
        log = self.read(self.team / "state" / "team-refusals.log")
        assert "REFUSED close A by B" in log
        self.panes((CHILD_B, "LEAD-X"))
        allowed = self.cli("close", "A", seat="LEAD-X")
        assert allowed.returncode == 0, allowed.stderr

    def test_ledger_ready_lists_units_whose_blockers_closed(self):
        """A unit with after= is not ready, nor startable, before its blocker closes."""
        self.spec()
        note = "builder=B checkers=- after=u1 next"
        later = self.cli("ledger", "u2", "spec", "-", "-", note, seat="LEAD-X")
        assert later.returncode == 0, later.stderr
        ready = self.cli("ledger", "ready")
        assert [row.split("\t")[0] for row in ready.stdout.splitlines()] == ["u1"]
        early = self.cli("ledger", "u2", "start", seat="B")
        assert early.returncode == 2
        assert "unit u2 waits for u1 (spec)" in early.stderr

    def test_wait_returns_on_a_child_news_and_checks_in_at_timeout(self):
        """`wait`: a child that ended since the last wait is news; working: CHECK-IN."""
        self.register("A", parent="LEAD-X")
        rows = [{"surface_id": SURFACE, "state": "working"}]
        self.answers["system.agent_status"] = {"surfaces": rows}
        seen = self.cli("wait", "--children", "any", "--timeout", "1", seat="LEAD-X")
        assert seen.returncode == 3, seen.stdout + seen.stderr
        rows[0]["state"] = "done"
        news = self.cli("wait", "--children", "any", seat="LEAD-X")
        assert news.returncode == 0, news.stderr
        assert news.stdout.strip() == "NEWS A done"
        rows[0]["state"] = "working"
        began = time.monotonic()
        check = self.cli("wait", "--children", "all", "--timeout", "2", seat="LEAD-X")
        assert check.returncode == 3
        assert check.stdout.strip() == "CHECK-IN after 2 s: A working"
        assert time.monotonic() - began < 10
        orphan = self.cli("wait", seat="B")
        assert orphan.returncode == 2
        assert "B has no open child seat" in orphan.stderr

    def test_send_if_idle_defers_while_the_seat_works(self):
        """`send --if-idle` to a working seat: DEFERRED, queued in the journal, not typed."""
        self.register("A")
        rows = [{"surface_id": SURFACE, "state": "working"}]
        self.answers["system.agent_status"] = {"surfaces": rows}
        sent = self.cli("send", "A", "later please", "--if-idle", seat="LEAD-X")
        assert sent.returncode == 3, sent.stdout + sent.stderr
        assert (
            "DEFERRED A: its turn has not ended (working); message m0001-00"
            in sent.stdout
        )
        assert "terminal.paste" not in self.methods()
        mailbox = (self.team / "seats" / "A" / "MAILBOX.md").read_text()
        assert mailbox.endswith(" from LEAD-X | later please | -\n")

    def test_idle_gate_is_off_unless_the_team_opts_in(self):
        """TEAM-REVIEW 9: TEAM_SEAT alone (a running team's seat) gets no gate."""
        self.spec()
        started = self.cli("ledger", "u1", "start")
        assert started.returncode == 0, started.stderr
        assert self.cli("idle-gate").stdout.strip() == "{}"
        assert self.cli("idle-gate", config=False).stdout.strip() == "{}"
        assert not (self.team / "seats" / "A" / ".idle-gated").exists()
        opted = self.config.read_text() + "idle_gate = true\n"
        _ = self.config.write_text(opted, encoding="utf-8")
        gate = json.loads(self.cli("idle-gate").stdout)
        assert cast("dict[str, str]", gate)["decision"] == "block"

    def test_idle_gate_refuses_one_stop_per_open_unit(self):
        """The Stop hook gate blocks once while A's unit has no staged event."""
        self.spec()
        started = self.cli("ledger", "u1", "start")
        assert started.returncode == 0, started.stderr
        gate = self.cli("idle-gate", extra={"CMUX_TEAM_IDLE_GATE": "1"})
        assert gate.returncode == 0, gate.stderr
        decision = cast("dict[str, str]", json.loads(gate.stdout))
        assert decision["decision"] == "block"
        assert decision["reason"].startswith("unit u1 is still open on you (started)")
        on = {"CMUX_TEAM_IDLE_GATE": "1"}
        assert self.cli("idle-gate", extra=on).stdout.strip() == "{}"
        assert self.cli("idle-gate", seat="B", extra=on).stdout.strip() == "{}"
        assert self.methods() == []

    def test_open_refusals_come_before_any_pane(self):
        """No shim, an unknown or codex role, or no brief: no split is asked."""
        missing = self.cli("open", "NEW", "--role", "builder")
        assert missing.returncode == 2
        assert "write " in missing.stderr
        _ = (self.team / "briefs" / "NEW.md").write_text("brief", encoding="utf-8")
        no_shim = self.cli("open", "NEW", "--role", "builder")
        assert no_shim.returncode == 2
        assert "no wrapper shim in this pane" in no_shim.stderr
        unknown = self.cli("open", "NEW", "--role", "nobody")
        assert "role 'nobody' has no model" in unknown.stderr
        given = self.cli("open", "NEW", "--model", "claude-sonnet-5-5", config=False)
        assert "no wrapper shim in this pane" in given.stderr
        # A Codex role opens a Codex seat (unit 8): it needs the pane's Codex shim.
        codex = self.cli("open", "NEW", "--role", "helper")
        needs = "no codex wrapper shim in this pane (CMUX_CODEX_WRAPPER_SHIM)"
        assert needs in codex.stderr
        # An agy role needs the pane's agy shim; a Claude shim alone does not start it.
        claude_shim = {"CMUX_CLAUDE_WRAPPER_SHIM": "/bin/sh"}
        agy = self.cli("open", "NEW", "--role", "gemini", extra=claude_shim)
        assert agy.returncode == 2
        assert "no agy wrapper shim in this pane (CMUX_AGY_WRAPPER_SHIM)" in agy.stderr
        assert "surface.split" not in self.methods()

    # MARK: TEAM-REVIEW counter-examples (the reviewer's inputs), then round 2 additions

    def send_numbered(self, index: int) -> subprocess.CompletedProcess[str]:
        """Send message `index` (a 200-character body) to seat A as O."""
        return self.cli("send", "A", f"message-{index:03d}-{BODY}", seat="O")

    def test_review_1_parallel_sends_keep_every_line(self):
        """TEAM-REVIEW 1: PARALLEL senders at once keep each exported line whole."""
        self.register("A", surface=CHILD_A)
        for existing in (False, True):
            box = self.team / "seats" / "A" / "MAILBOX.md"
            if existing:
                _ = box.write_text("", encoding="utf-8")
            with ThreadPoolExecutor(PARALLEL) as pool:
                results = list(pool.map(self.send_numbered, range(PARALLEL)))
            text = box.read_text(encoding="utf-8")
            whole = {
                line.split("| ", 1)[1]
                for line in text.splitlines()
                if "| message-" in line and line.endswith(f"{BODY} | -")
            }
            assert len(whole) == PARALLEL, f"{len(whole)} whole lines of {PARALLEL}"
            assert len(text.splitlines()) == PARALLEL
            # Each send landed in the (fake) journal: SENT, exit 0, nothing typed.
            assert {result.returncode for result in results} == {0}
            assert "terminal.paste" not in self.methods()
            box.unlink()

    def test_review_2_unverified_send_is_not_submitted(self):
        """TEAM-REVIEW 2, unit 2: a send is never typed, so no unproven paste can count.

        It is SENT once the journal holds it; the scripts' checkpoint keeps only their
        keys and covers the exported line, so their sweep never types it.
        """
        self.register("A", surface=CHILD_A)
        self.answers["surface.input_state"] = {"state": "empty", "agent": True}
        self.answers["events.stream"] = None
        sent = self.cli("send", "A", "hello", seat="O")
        assert sent.returncode == 0, sent.stdout
        assert "SENT A: message m0001-00 queued" in sent.stdout
        assert "terminal.paste" not in self.methods()
        stored = self.checkpoint("A")
        assert set(stored) <= SCRIPT_KEYS
        assert cast("dict[str, int]", stored["confirmed"])["lines"] == 1
        assert (self.team / "state" / "read-mark" / "A").read_text() == "1\n"

    def test_review_3_wait_any_blocks_while_a_child_was_already_idle(self):
        """TEAM-REVIEW 3: B idle from the start, C working: CHECK-IN; C done is news."""
        self.register("B", parent="A", surface=CHILD_B)
        self.register("C", parent="A", surface=CHILD_C)
        rows = [
            {"surface_id": CHILD_B, "state": "done"},
            {"surface_id": CHILD_C, "state": "working"},
        ]
        self.answers["system.agent_status"] = {"surfaces": rows}
        start = time.monotonic()
        limit = str(WAIT_LIMIT_S)
        waited = self.cli("wait", "--children", "any", "--timeout", limit, seat="A")
        took = time.monotonic() - start
        assert (
            took >= WAIT_LIMIT_S - 0.5
        ), f"returned after {took:.1f} s: {waited.stdout}"
        assert waited.returncode == 3
        assert waited.stdout.strip() == f"CHECK-IN after {limit} s: B done, C working"
        rows[1]["state"] = "done"
        start = time.monotonic()
        news = self.cli("wait", "--children", "any", "--timeout", limit, seat="A")
        assert news.stdout.strip() == "NEWS C done", news.stdout
        assert time.monotonic() - start < WAIT_LIMIT_S - 1

    def test_review_4_close_of_a_gone_pane_closes_the_seat(self):
        """TEAM-REVIEW 4: surface.close refused as not found still closes the seat."""
        self.register("A", surface=CHILD_A)
        self.register("B", parent="A", surface=CHILD_B)
        _ = (self.team / "seats/B/HANDOVER.md").write_text("done\n", encoding="utf-8")
        self.answers["surface.close"] = None
        self.panes((CHILD_A, "A"))
        closed = self.cli("close", "B", seat="A")
        assert closed.returncode == 0, closed.stdout + closed.stderr
        assert "its pane was already gone" in closed.stdout
        listed = self.cli("ls", "--json", seat="A").stdout
        seats = [cast("dict[str, str]", row)["seat"] for row in json.loads(listed)]
        assert seats == ["A"], listed

    def test_review_5_unconfirmed_open_is_recorded_and_never_doubled(self):
        """TEAM-REVIEW 5: NOT CONFIRMED records the pane; a second open is refused."""
        brief = self.team / "briefs" / "R3.md"
        _ = brief.write_text("brief", encoding="utf-8")
        self.answers["surface.split"] = {
            "surface_id": CHILD_C,
            "surface_ref": "surface:42",
        }
        launch = {
            "CMUX_CLAUDE_WRAPPER_SHIM": "/usr/bin/true",
            "CMUX_WORKSPACE_ID": WORKSPACE,
        }
        first = self.cli("open", "R3", "--timeout", "1", seat="O", extra=launch)
        assert first.returncode == 1, first.stdout + first.stderr
        assert "NOT CONFIRMED R3 on surface:42" in first.stdout
        assert "recorded as open" in first.stdout
        registry = (self.team / "state" / "seats.tsv").read_text().splitlines()
        assert [row.split("\t")[1:3] for row in registry] == [["R3", "open"]]
        assert registry[0].split("\t")[4] == CHILD_C
        second = self.cli("open", "R3", "--timeout", "1", seat="O", extra=launch)
        assert second.returncode == 2
        assert "R3: it already has a pane, surface:42" in second.stderr
        assert self.methods().count("surface.split") == 1

    def test_open_refuses_below_the_disk_floor_before_any_pane(self):
        """The owner's disk rule: a raised floor out of reach refuses, nothing split."""
        _ = (self.team / "briefs" / "NEW.md").write_text("brief", encoding="utf-8")
        floor = self.config.read_text() + "open_min_free_disk_gib = 1000000\n"
        _ = self.config.write_text(floor, encoding="utf-8")
        launch = {
            "CMUX_CLAUDE_WRAPPER_SHIM": "/usr/bin/true",
            "CMUX_WORKSPACE_ID": WORKSPACE,
        }
        refused = self.cli("open", "NEW", seat="O", extra=launch)
        assert refused.returncode == 2
        assert "GiB of disk free, below the 1000000 GiB floor" in refused.stderr
        mem = self.config.read_text().replace(
            "open_floor_percent = 0", "open_floor_percent = 100"
        )
        _ = self.config.write_text(
            mem.replace("open_min_free_disk_gib = 1000000\n", "")
        )
        memory = self.cli("open", "NEW", seat="O", extra=launch)
        assert memory.returncode == 2
        floor = "it must be above the 100 % floor (team.toml [watch] open_floor_percent"
        assert floor in memory.stderr, memory.stderr
        assert "surface.split" not in self.methods()

    def test_review_6_after_cycle_and_untellable_seats_are_refused(self):
        """TEAM-REVIEW 6: a cycle, a closed builder or a folderless one: spec exit 2."""
        one = "builder=A checkers=B lander=- after=u2 one"
        two = "builder=B checkers=A lander=- after=u1 two"
        first = self.cli("ledger", "u1", "spec", "-", "-", one, seat="O")
        assert first.returncode == 0, first.stderr
        second = self.cli("ledger", "u2", "spec", "-", "-", two, seat="O")
        assert second.returncode == 2
        assert "after= makes a cycle u2 -> u1 -> u2" in second.stderr
        self.register("B", parent="A", surface=CHILD_B)
        registry = self.team / "state" / "seats.tsv"
        closing = registry.read_text().replace("\topen\t", "\tclose\t")
        with registry.open("a", encoding="utf-8") as book:
            _ = book.write(closing)
        before = self.ledger()
        note = "builder=B checkers=A lander=- for a closed seat"
        closed = self.cli("ledger", "u9", "spec", "-", "-", note, seat="O")
        assert closed.returncode == 2
        assert "B is a closed seat" in closed.stderr
        nobody = "builder=ZED checkers=A lander=- for no folder"
        folderless = self.cli("ledger", "u8", "spec", "-", "-", nobody, seat="O")
        assert folderless.returncode == 2
        assert "ZED has no seat folder" in folderless.stderr
        assert self.ledger() == before

    def test_review_7_close_refused_while_mail_is_undelivered(self):
        """TEAM-REVIEW 7: an order B never received keeps B open."""
        self.register("B", parent="A", surface=CHILD_B)
        mailbox = "12:00:00Z from A | an order B never received\n"
        _ = (self.team / "seats/B/MAILBOX.md").write_text(mailbox, encoding="utf-8")
        (self.team / "state" / "read-mark").mkdir()
        _ = (self.team / "state" / "read-mark" / "B").write_text("0\n")
        time.sleep(1.1)
        _ = (self.team / "seats/B/HANDOVER.md").write_text("done\n", encoding="utf-8")
        self.panes((CHILD_A, "A"))
        closed = self.cli("close", "B", seat="A")
        assert closed.returncode == 2, closed.stdout
        assert "mailbox line 1 not delivered yet" in closed.stderr
        assert "surface.close" not in self.methods()

    def test_review_8_lineage_needs_the_callers_pane(self):
        """TEAM-REVIEW 8: a stranger naming the parent is refused; the parent passes."""
        self.register("B", parent="A", surface=CHILD_B)
        self.register("STRANGER", surface=CHILD_C)
        _ = (self.team / "seats/B/HANDOVER.md").write_text("done\n", encoding="utf-8")
        refused = self.cli("close", "B", seat="STRANGER")
        assert refused.returncode == 2
        unproven = self.cli("close", "B", seat="A")
        assert unproven.returncode == 2
        assert "TEAM_SEAT=A is not proven" in unproven.stderr
        self.panes((CHILD_C, "STRANGER"))
        posing = self.cli("close", "B", seat="A")
        assert posing.returncode == 2
        assert (
            "TEAM_SEAT is A, but this command runs in STRANGER's pane" in posing.stderr
        )
        bare = self.cli("close", "B", seat="")
        assert bare.returncode == 2
        assert "B was opened by A, not by STRANGER" in bare.stderr
        assert "surface.close" not in self.methods()
        self.panes((CHILD_A, "A"))
        allowed = self.cli("close", "B", seat="A")
        assert allowed.returncode == 0, allowed.stdout + allowed.stderr

    def test_round3_1_a_lead_closes_its_own_helper_in_a_respawned_pane(self):
        """TEAM-REVIEW round 2 HIGH, live: P1 opened C1, then P1's close was refused.

        Respawned panes: the tree names no terminal. P1's agent names its pane in its
        own environment, which proves P1 even without TEAM_SEAT (a rotation relaunch
        drops it). A stranger posing as P1, a forged id under the stranger's agent and
        the stranger's bare call are refused.
        """
        _ = (self.team / "briefs" / "C1.md").write_text("brief", encoding="utf-8")
        self.register("P1", surface=CHILD_A)
        self.register("X", surface=CHILD_C)
        self.panes((CHILD_A, "P1"), (CHILD_C, "X"), on_terminal=())
        split = {"surface_id": CHILD_B, "surface_ref": "surface:42"}
        self.answers["surface.split"] = split
        launch = {
            "CMUX_CLAUDE_WRAPPER_SHIM": "/usr/bin/true",
            "CMUX_WORKSPACE_ID": WORKSPACE,
        }
        opened = self.cli(
            "open", "C1", "--timeout", "1", seat="P1", extra=launch, agents=(CHILD_A,)
        )
        assert "recorded as open" in opened.stdout, opened.stdout + opened.stderr
        rows = (self.team / "state" / "seats.tsv").read_text().splitlines()
        assert rows[-1].split("\t")[1] == "C1"
        assert rows[-1].split("\t")[11] == "P1"  # parent: cell 12 of 14
        (self.team / "seats" / "C1").mkdir(exist_ok=True)
        _ = (self.team / "seats/C1/HANDOVER.md").write_text("done\n", encoding="utf-8")
        forged = {"CMUX_SURFACE_ID": CHILD_A}
        posing = self.cli("close", "C1", seat="P1", extra=forged, agents=(CHILD_C,))
        assert posing.returncode == 2
        assert "TEAM_SEAT is P1, but this command runs in X's pane" in posing.stderr
        below = self.cli("close", "C1", seat="P1", agents=(CHILD_C, CHILD_A))
        assert below.returncode == 2
        assert "runs in X's pane" in below.stderr, below.stderr
        bare = self.cli("close", "C1", seat="", agents=(CHILD_C,))
        assert bare.returncode == 2
        assert "C1 was opened by P1, not by X" in bare.stderr, bare.stderr
        assert "surface.close" not in self.methods()
        # The team store's open gave C1 its unit c1, and gate G3 keeps a seat with
        # an open unit: P1, its checker, drops it first, and C1 reads that news.
        drop = ("ledger", "c1", "dropped", "-", "-", "not needed")
        dropped = self.cli(*drop, seat="P1", agents=(CHILD_A,))
        assert dropped.returncode == 0, dropped.stdout + dropped.stderr
        self.mark_read("C1")
        closed = self.cli("close", "C1", seat="", agents=(CHILD_A,))
        assert closed.returncode == 0, closed.stdout + closed.stderr
        assert "CLOSED C1" in closed.stdout

    def test_round3_2_one_terminal_named_twice_is_never_the_first_pane(self):
        """TEAM-REVIEW round 2 LOW: the tree named one terminal for two panes.

        Same inputs as the reviewer's case. Without an agent naming the pane, A is
        refused by name, never taken for X; with A's agent above it, A closes B.
        """
        self.register("X", surface=CHILD_C)
        self.register("A", surface=CHILD_A)
        self.register("B", parent="A", surface=CHILD_B)
        _ = (self.team / "seats/B/HANDOVER.md").write_text("done\n", encoding="utf-8")
        self.panes((CHILD_C, "X"), (CHILD_A, "A"), (CHILD_B, "B"), on_terminal=(0, 1))
        unproven = self.cli("close", "B", seat="A")
        assert unproven.returncode == 2
        assert "is named by 2 panes (X, A)" in unproven.stderr, unproven.stderr
        assert "X's pane" not in unproven.stderr
        closed = self.cli("close", "B", seat="A", agents=(CHILD_A,))
        assert closed.returncode == 0, closed.stdout + closed.stderr

    def test_round3_3_usage_says_the_open_floors(self):
        """TEAM-REVIEW round 2 note: the usage names both open floors and their keys."""
        usage = self.cli("help").stdout
        assert "15 GiB" in usage
        assert "[watch] open_floor_percent, default 10" in usage

    def test_review_10_stalled_unit_reads_as_given_and_wakes_once(self):
        """TEAM-REVIEW 10: first=0.05 prints 0.05; watch tells builder and lead once."""
        note = "builder=A checkers=B lander=- first=0.05 quick"
        opened = self.cli("ledger", "u1", "spec", "-", "-", note, seat="LEAD-X")
        assert opened.returncode == 0, opened.stderr
        time.sleep(3.5)
        idle = self.cli("idle")
        assert "STALLED\tu1: not started 0." in idle.stdout, idle.stdout
        assert "(first=0.05)" in idle.stdout
        watch = self.cli("watch", seat="")
        assert watch.returncode == 0, watch.stderr
        told = [line for line in watch.stdout.splitlines() if "STALLED" in line]
        assert len(told) == 2, watch.stdout
        assert "told A:" in told[0]
        assert "told LEAD-X:" in told[1]
        for seat in ("A", "LEAD-X"):
            box = (self.team / "seats" / seat / "MAILBOX.md").read_text()
            assert box.count("from WATCH | STALLED u1:") == 1
        again = self.cli("watch", seat="")
        assert "STALLED" not in again.stdout

    def test_a_proven_delivery_writes_the_scripts_checkpoint(self):
        """One read mark: an exported line confirms the scripts' checkpoint their way.

        When every older line was delivered, the checkpoint holds only the keys
        scripts/notify_due.py loads, confirmed at the mailbox's end (lines, inode,
        device, byte offset), and read-mark exports the count. Older lines the scripts
        have not delivered stay theirs: the mark does not move past them.
        """
        self.register("A", surface=CHILD_A)
        box = self.team / "seats" / "A" / "MAILBOX.md"
        _ = box.write_text("one\ntwo\n", encoding="utf-8")
        self.mark_read("A")
        sent = self.cli("send", "A", "three", seat="O")
        assert sent.returncode == 0, sent.stdout + sent.stderr
        stored = self.checkpoint("A")
        assert set(stored) <= SCRIPT_KEYS
        stat = box.stat()
        expected = {"lines": 3, "inode": stat.st_ino, "device": stat.st_dev}
        expected["offset"] = stat.st_size
        assert stored["confirmed"] == expected
        assert (self.team / "state" / "read-mark" / "A").read_text() == "3\n"
        _ = box.write_text(box.read_text() + "four, from the scripts\n")
        later = self.cli("send", "A", "five", seat="O")
        assert later.returncode == 0, later.stdout + later.stderr
        assert cast("dict[str, int]", self.checkpoint("A")["confirmed"])["lines"] == 3
        assert "terminal.paste" not in self.methods()

    def test_watch_types_no_waiting_mail(self):
        """No typed sweep (lead, 16:08Z): an idle seat's waiting lines are left."""
        self.register("B", surface=CHILD_B)
        _ = (self.team / "seats" / "B" / "MAILBOX.md").write_text("order\n")
        rows = [{"surface_id": CHILD_B, "state": "done"}]
        self.answers["system.agent_status"] = {"surfaces": rows}
        self.answers["surface.input_state"] = {"state": "empty", "agent": True}
        watched = self.cli("watch", seat="")
        assert watched.returncode == 0, watched.stderr
        assert watched.stdout.strip() == ""
        assert "terminal.paste" not in self.methods()

    @staticmethod
    def read(path: Path) -> str:
        """Read a file's text, or nothing when it does not exist yet."""
        return path.read_text(encoding="utf-8") if path.exists() else ""


if __name__ == "__main__":
    _ = unittest.main()
