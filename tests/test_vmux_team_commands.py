#!/usr/bin/env python3
"""Exercise `cmux team open|send|ledger|idle|close` on a private fake app socket.

Each test is a counter-example or a proof that one command does what it says and writes
nothing when it refuses. The CLI is CMUX_CLI_BIN; the hook store, team store and account
pool point at empty temporary folders, so no live session or pane is ever touched.
Cost: one CLI process per step (well under a second each); the wake test waits at most
WAKE_WAIT_S for the detached wake's log line.
"""

from __future__ import annotations

import os
import json
import time
import tempfile
import unittest
import threading
import subprocess
import socketserver

from pathlib import Path
from typing import cast, final, override

WAKE_WAIT_S = 15.0
SURFACE = "C69CEE0E-6FD0-43B9-BB2D-95537A12DDFD"
WORKSPACE = "4BD629BA-E63C-42B7-B557-8F13BFF09192"
TEAM_TOML = """[team]
name = "Test team"
lead = "LEAD-X"
[models]
builder = "claude claude-opus-5-5"
helper = "codex gpt-6"
[accounts]
full_use = 0.95
"""


@final
class FakeAppServer(socketserver.ThreadingUnixStreamServer):
    """A Unix socket that answers v2 requests from a table and records every method."""

    daemon_threads: bool = True

    def __init__(self, path: str, answers: dict[str, object]) -> None:
        """Bind the socket; `answers` maps a method to its result, None for an error."""
        super().__init__(path, FakeAppHandler)
        self.answers: dict[str, object] = answers
        self.requests: list[tuple[str, dict[str, object]]] = []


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
        self.answers = {}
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
        self, *words: str, seat: str = "A", config: bool = True, cwd: Path | None = None
    ) -> subprocess.CompletedProcess[str]:
        """Run the CLI on the fake socket, with the team file or none, empty stores."""
        keep = ("PATH", "HOME", "TMPDIR", "USER", "LANG")
        environment = {key: os.environ[key] for key in keep if key in os.environ}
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
        return subprocess.run(
            [*command, "team", words[0], *team, *words[1:]],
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

    def register(self, seat: str, parent: str = "-") -> None:
        """Write an open registry line for a seat on the fake pane."""
        cells = ["2026-12-06T12:00:00Z", seat, "open", WORKSPACE, SURFACE]
        cells += ["surface:7", "-", "builder", "claude-opus-5-5", "1", "s-1", parent]
        with (self.team / "state" / "seats.tsv").open("a", encoding="utf-8") as book:
            _ = book.write("\t".join(cells) + "\n")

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
        """A staged hash goes to the checker's mailbox and starts a verified wake."""
        self.spec()
        mailbox = self.team / "seats" / "A" / "MAILBOX.md"
        assert "LEDGER unit u1 is opened for you by LEAD-X" in mailbox.read_text()
        proof = "seats/A/MAILBOX.md"
        staged = self.cli("ledger", "u1", "staged", "abc1234", proof, "done")
        assert staged.returncode == 0, staged.stderr
        assert "told: B" in staged.stdout
        rows = [row.split("\t") for row in self.ledger().splitlines()]
        assert [row[3] for row in rows] == ["spec", "staged"]
        note = (self.team / "seats" / "B" / "MAILBOX.md").read_text()
        assert "unit u1 is staged at abc1234 by A" in note
        log = self.team / "state" / "team-wakes.log"
        deadline = time.monotonic() + WAKE_WAIT_S
        while time.monotonic() < deadline and "UNSUBMITTED B" not in self.read(log):
            time.sleep(0.1)
        # B has no open pane in the registry: the wake must say so, never claim a send.
        assert (
            "UNSUBMITTED B: not an open seat of this team; lines 1-1 wait"
            in self.read(log)
        )
        assert "SUBMITTED B:" not in self.read(log).replace("UNSUBMITTED B:", "")

    def test_ledger_refuses_a_proof_path_that_does_not_exist(self):
        """A proof that names no file is refused before anything is written."""
        self.spec()
        before = self.ledger()
        staged = self.cli("ledger", "u1", "staged", "abc1234", "nowhere.md:3", "x")
        assert staged.returncode == 2
        assert "proof path 'nowhere.md:3' does not exist" in staged.stderr
        assert self.ledger() == before

    def test_send_to_a_pane_without_an_agent_is_unsubmitted(self):
        """No agent in the pane: the line waits in the mailbox, nothing is typed."""
        self.register("A")
        self.answers["surface.input_state"] = {
            "surface_id": SURFACE,
            "agent": False,
            "state": "unknown",
        }
        sent = self.cli("send", "A", "hello there")
        assert sent.returncode == 1, sent.stdout + sent.stderr
        assert "UNSUBMITTED A: no agent runs in its pane surface:7" in sent.stdout
        assert "terminal.paste" not in self.methods()
        mailbox = (self.team / "seats" / "A" / "MAILBOX.md").read_text()
        assert mailbox.endswith(" from A | hello there\n")
        assert not (self.team / "seats" / "A" / ".delivered").exists()

    def test_send_to_an_unknown_seat_is_unsubmitted(self):
        """A seat missing from the registry is UNSUBMITTED without any app request."""
        sent = self.cli("send", "B", "hello")
        assert sent.returncode == 1
        assert "UNSUBMITTED B: not an open seat of this team" in sent.stdout
        assert "terminal.paste" not in self.methods()
        nobody = self.cli("send", "ZED", "hello")
        assert "UNSUBMITTED ZED: no seat folder" in nobody.stdout
        assert not (self.team / "seats" / "ZED").exists()

    def test_delivered_lines_are_never_typed_again(self):
        """Lines under the read mark are not delivered again: no app request at all."""
        self.register("A")
        box = self.team / "seats" / "A"
        _ = (box / "MAILBOX.md").write_text("one\ntwo\n", encoding="utf-8")
        _ = (box / ".delivered").write_text("2\n", encoding="utf-8")
        again = self.cli("deliver", "A")
        assert again.returncode == 0, again.stdout + again.stderr
        assert "NOTHING NEW A: 2 mailbox lines, all delivered" in again.stdout
        assert self.methods() == []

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
        staged = self.cli("ledger", "u9", "staged", "abc1234", seat="A", config=False)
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
        assert "HANDOVER.md is missing or empty" in refused.stderr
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
        staged = self.cli(
            "ledger", "u9", "staged", "abc1234", config=False, cwd=elsewhere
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
        """A seat closes only panes it opened or their descendants; refusal logged."""
        self.register("A", parent="LEAD-X")
        _ = (self.team / "seats" / "A" / "HANDOVER.md").write_text(
            "x", encoding="utf-8"
        )
        refused = self.cli("close", "A", seat="B")
        assert refused.returncode == 2
        assert "A was opened by LEAD-X, not by B or a seat it opened" in refused.stderr
        assert "surface.close" not in self.methods()
        log = self.read(self.team / "state" / "team-refusals.log")
        assert "REFUSED close A by B" in log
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
        """`wait`: an ended child is news at once; a working one gives CHECK-IN."""
        self.register("A", parent="LEAD-X")
        rows = [{"surface_id": SURFACE, "state": "done"}]
        self.answers["system.agent_status"] = {"surfaces": rows}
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
        """`send --if-idle` to a working seat: DEFERRED, line kept, nothing typed."""
        self.register("A")
        rows = [{"surface_id": SURFACE, "state": "working"}]
        self.answers["system.agent_status"] = {"surfaces": rows}
        sent = self.cli("send", "A", "later please", "--if-idle", seat="LEAD-X")
        assert sent.returncode == 3, sent.stdout + sent.stderr
        assert "DEFERRED A: its turn has not ended (working)" in sent.stdout
        assert "terminal.paste" not in self.methods()
        mailbox = (self.team / "seats" / "A" / "MAILBOX.md").read_text()
        assert mailbox.endswith(" from LEAD-X | later please\n")

    def test_idle_gate_refuses_one_stop_per_open_unit(self):
        """The Stop hook gate blocks once while A's unit has no staged event."""
        self.spec()
        started = self.cli("ledger", "u1", "start")
        assert started.returncode == 0, started.stderr
        gate = self.cli("idle-gate")
        assert gate.returncode == 0, gate.stderr
        decision = cast("dict[str, str]", json.loads(gate.stdout))
        assert decision["decision"] == "block"
        assert decision["reason"].startswith("unit u1 is still open on you (started)")
        assert self.cli("idle-gate").stdout.strip() == "{}"
        assert self.cli("idle-gate", seat="B").stdout.strip() == "{}"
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
        codex = self.cli("open", "NEW", "--role", "helper")
        assert "only claude seats open here" in codex.stderr
        assert "surface.split" not in self.methods()

    @staticmethod
    def read(path: Path) -> str:
        """Read a file's text, or nothing when it does not exist yet."""
        return path.read_text(encoding="utf-8") if path.exists() else ""


if __name__ == "__main__":
    _ = unittest.main()
