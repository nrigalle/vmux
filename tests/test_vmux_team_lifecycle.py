"""Unit 5 of `cmux team` (DESIGN.md section 1 notifier, lead gone; section 4 row 5).

The CLI side of unit 5 on a private fake app: `ack`, `adopt`, `revive`, the
automatic unit started at open, and a seat the app restored (no TEAM_SEAT,
VMUX_TEAM_FOLDER or VMUX_TEAM_CONFIG left) still finding its named team and lead
by its pane's record. Each test holds a counter-example that must be refused by
name (exit 2, nothing written) next to the case that must pass. The hook store,
team store and account pool point at empty temporary folders, so no live session
or pane is touched. CPU only: one CLI process a step, well under a second each;
the two opens wait their 1 s brief timeout.
Run: CMUX_CLI_BIN=<cli> python3 -B tests/test_vmux_team_lifecycle.py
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

REFUSED = 2
PS_FIELDS = 2
NOT_CONFIRMED = 1
LEAD_CELLS = 14
SURFACE = "C69CEE0E-6FD0-43B9-BB2D-95537A12DDFD"
WORKSPACE = "4BD629BA-E63C-42B7-B557-8F13BFF09192"
CHILD_A = "0A0A0A0A-1111-4111-8111-111111111111"
CHILD_B = "0B0B0B0B-2222-4222-8222-222222222222"
CHILD_C = "0C0C0C0C-3333-4333-8333-333333333333"
STABLE_A = "5A5A5A5A-1111-4111-8111-111111111111"
LEAD_PANE = "1EAD1EAD-0000-4000-8000-000000000001"
NEW_PANE = "0E110E11-0000-4000-8000-000000000002"
SPLIT = {"surface_id": CHILD_C, "surface_ref": "surface:42"}
LAUNCH = {"CMUX_CLAUDE_WRAPPER_SHIM": "/usr/bin/true", "CMUX_WORKSPACE_ID": WORKSPACE}
TEAM_TOML = """[team]
name = "Test team"
lead = "LEAD-X"
[watch]
open_floor_percent = 0
"""


@final
class FakeApp(socketserver.ThreadingUnixStreamServer):
    """A Unix socket that answers v2 requests from a table and records each method."""

    daemon_threads: bool = True

    def __init__(self, path: str, answers: dict[str, object]) -> None:
        """Bind the socket; `answers` maps a method to its result (None: not_found)."""
        super().__init__(path, FakeAppHandler)
        self.answers: dict[str, object] = answers
        self.methods: list[str] = []


class FakeAppHandler(socketserver.StreamRequestHandler):
    """One CLI connection: a JSON request a line, a JSON reply a line."""

    @override
    def handle(self) -> None:
        """Reply to each line from the table; None is not_found."""
        app = cast("FakeApp", self.server)
        for raw in self.rfile:
            if not raw.startswith(b"{"):
                _ = self.wfile.write(b"OK\n")
                continue
            request = cast("dict[str, object]", json.loads(raw))
            method = str(request["method"])
            app.methods.append(method)
            answer = app.answers.get(method, {})
            reply: dict[str, object] = {"id": request["id"], "ok": False}
            if answer is None:
                reply["error"] = {"code": "not_found", "message": method}
            else:
                reply |= {"ok": True, "result": answer}
            _ = self.wfile.write(json.dumps(reply).encode() + b"\n")


def caller_tty() -> str:
    """Name the terminal of the nearest ancestor that has one, as the CLI finds it."""
    pid = os.getpid()
    while pid > 1:
        ps = ["/bin/ps", "-o", "ppid=,tty=", "-p", str(pid)]
        words = subprocess.run(ps, capture_output=True, text=True, check=False).stdout
        cells = words.split()
        if len(cells) != PS_FIELDS:
            return ""
        if cells[1] not in {"??", "-"}:
            return cells[1]
        pid = int(cells[0])
    return ""


@final
class LifecycleTest(unittest.TestCase):
    """`ack`, `adopt`, `revive`, the unit started at open, a restored seat."""

    def __init__(self, method: str = "runTest") -> None:
        """Declare the fixture; setUp fills it for each test."""
        super().__init__(method)
        self.tmp: Path = Path()
        self.team: Path = Path()
        self.config: Path = Path()
        self.answers: dict[str, object] = {}
        self.app: FakeApp | None = None
        self.thread: threading.Thread | None = None

    @override
    def setUp(self) -> None:
        """Make a named team folder (lead LEAD-X), its team file and the fake app."""
        self.tmp = Path(tempfile.mkdtemp(prefix="vlife-", dir="/tmp"))
        self.team = self.tmp / "team"
        for folder in ("briefs", "state", "seats/A", "seats/B", "seats/LEAD-X"):
            (self.team / folder).mkdir(parents=True)
        (self.tmp / "elsewhere").mkdir()
        self.config = self.tmp / "team.toml"
        header = f'[team]\nfolder = "{self.team}"\n'
        _ = self.config.write_text(TEAM_TOML.replace("[team]\n", header))
        self.answers = {
            "agent.message.send": {"id": "m0001-0000", "state": "queued"},
            "agent.message.list": {"messages": []},
        }
        self.app = FakeApp(str(self.tmp / "app.sock"), self.answers)
        self.thread = threading.Thread(target=self.app.serve_forever)
        self.thread.start()

    @override
    def tearDown(self) -> None:
        """Stop the fake app and remove the temporary folder."""
        if self.app is not None:
            self.app.shutdown()
            self.app.server_close()
        if self.thread is not None:
            self.thread.join()
        _ = subprocess.run(["/bin/rm", "-rf", str(self.tmp)], check=False)

    def cli(
        self,
        *words: str,
        team: list[str] | None = None,
        extra: dict[str, str] | None = None,
        cwd: Path | None = None,
    ) -> subprocess.CompletedProcess[str]:
        """Run `cmux team <words>` on the fake app (named team unless `team` says)."""
        keep = ("PATH", "HOME", "TMPDIR", "USER", "LANG")
        environment = {key: os.environ[key] for key in keep if key in os.environ}
        environment |= (extra or {}) | {
            "CMUX_CLI_SENTRY_DISABLED": "1",
            "VMUX_TEAMS_DIR": str(self.tmp / "teams"),
            "VMUX_CLAUDE_ACCOUNTS_DIR": str(self.tmp / "accounts"),
            "CMUX_CLAUDE_HOOK_STATE_PATH": str(self.tmp / "hooks.json"),
        }
        chosen = ["--config", str(self.config)] if team is None else team
        command = [os.environ["CMUX_CLI_BIN"], "--socket", str(self.tmp / "app.sock")]
        return subprocess.run(
            [*command, "team", words[0], *chosen, *words[1:]],
            env=environment,
            # Never the folder holding `team/`: `cmux team` would read it as a path.
            cwd=str(cwd or self.tmp / "elsewhere"),
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )

    def seat(self, name: str) -> dict[str, str]:
        """Give the launch environment of a seat the team opened."""
        return {"TEAM_SEAT": name}

    def methods(self) -> list[str]:
        """List the methods the CLI asked the fake app, in order."""
        return list(self.app.methods) if self.app else []

    def write(self, relative: str, text: str) -> Path:
        """Write a file under the team folder and give its path."""
        path = self.team / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        _ = path.write_text(text, encoding="utf-8")
        return path

    def read(self, relative: str, root: Path | None = None) -> str:
        """Read a file under the team folder (or `root`); empty when missing."""
        path = (root or self.team) / relative
        return path.read_text(encoding="utf-8") if path.exists() else ""

    def register(self, seat: str, parent: str, surface: str, stable: str = "-") -> None:
        """Write an open registry line for a seat on a fake pane."""
        cells = ["2026-12-07T04:00:00Z", seat, "open", WORKSPACE, surface, "surface:7"]
        cells += [stable, "builder", "haiku", "1", "s-1", parent, "claude", "-"]
        with (self.team / "state" / "seats.tsv").open("a", encoding="utf-8") as book:
            _ = book.write("\t".join(cells) + "\n")

    def panes(self, *panes: tuple[str, str]) -> None:
        """Answer system.tree with (surface, title) panes; the first is the caller's."""
        tty = caller_tty()
        assert tty, "no terminal above this test: the caller cannot be placed in a pane"
        rows = [
            {"id": surface, "ref": f"surface:{index}", "title": title, "tty": ""}
            for index, (surface, title) in enumerate(panes)
        ]
        rows[0]["tty"] = tty
        workspace = {"id": WORKSPACE, "panes": [{"surfaces": rows}]}
        self.answers["system.tree"] = {"windows": [{"workspaces": [workspace]}]}

    def test_open_starts_the_automatic_unit(self) -> None:
        """The seat's own unit is started at open, not left at spec (unit 1's limit)."""
        _ = self.write("briefs/R3.md", "build the thing\n")
        self.answers["surface.split"] = SPLIT
        opened = self.cli("open", "R3", "--timeout", "1", extra=self.seat("O") | LAUNCH)
        assert opened.returncode == NOT_CONFIRMED, opened.stdout + opened.stderr
        rows = [line.split("\t") for line in self.read("state/ledger.tsv").splitlines()]
        events = [row[1:4] for row in rows]
        assert events == [["r3", "O", "spec"], ["r3", "R3", "start"]]
        assert rows[1][6] == "started at open"

    def test_a_restored_seat_finds_its_named_team_by_its_pane(self) -> None:
        """No TEAM_SEAT, folder or config left: its pane record and team.toml decide."""
        self.register("LEAD-X", "-", SURFACE)
        self.register("A", "LEAD-X", CHILD_A, stable=STABLE_A)
        _ = self.write("team.toml", self.config.read_text(encoding="utf-8"))
        record = self.tmp / "teams" / "by-pane" / STABLE_A
        record.parent.mkdir(parents=True)
        folder = str(self.team)
        _ = record.write_text(f"{folder}\t{folder}\tA\tLEAD-X\n", encoding="utf-8")
        restored = {"CMUX_STABLE_SURFACE_ID": STABLE_A, "CMUX_SURFACE_ID": CHILD_A}
        sent = self.cli(
            "send",
            "lead",
            "restored and still here",
            team=[],
            extra=restored,
            cwd=self.tmp / "elsewhere",
        )
        assert sent.returncode == 0, sent.stdout + sent.stderr
        assert "SENT LEAD-X" in sent.stdout
        assert "agent.message.send" in self.methods()

    def test_ack_writes_one_acked_line_for_its_recipient(self) -> None:
        """A known key acked by its recipient; unknown or another seat's: refused."""
        sent = "2026-12-07T05:00:00Z\tA|gone|a\tLEAD-X\tgone\tsent\t1\t20.0\n"
        _ = self.write("state/wakes.tsv", sent)
        unknown = self.cli("ack", "A|gone|zz", extra=self.seat("LEAD-X"))
        assert unknown.returncode == REFUSED, unknown.stdout + unknown.stderr
        assert "no wake or board line has the key A|gone|zz" in unknown.stderr
        other = self.cli("ack", "A|gone|a", extra=self.seat("B"))
        assert other.returncode == REFUSED, other.stdout + other.stderr
        assert "A|gone|a is LEAD-X's to answer, not B's" in other.stderr
        assert self.read("state/wakes.tsv") == sent
        acked = self.cli("ack", "A|gone|a", extra=self.seat("LEAD-X"))
        assert acked.returncode == 0, acked.stdout + acked.stderr
        assert "ACKED A|gone|a (to LEAD-X)" in acked.stdout
        last = self.read("state/wakes.tsv").splitlines()[-1].split("\t")
        assert last[1:] == ["A|gone|a", "LEAD-X", "gone", "acked", "1", "-"]

    def test_revive_reopens_only_a_gone_pane_from_its_opener(self) -> None:
        """A live pane, or a stranger: refused; the opener: closed, reopened."""
        self.register("LEAD-X", "-", SURFACE)
        self.register("A", "LEAD-X", CHILD_A)
        self.register("B", "LEAD-X", CHILD_B)
        _ = self.write("briefs/A.md", "the task of A\n")
        self.answers["surface.split"] = SPLIT
        self.panes((SURFACE, "LEAD-X"))
        before = self.read("state/seats.tsv")
        alive = self.cli("revive", "A", extra=LAUNCH)
        assert alive.returncode == REFUSED, alive.stdout + alive.stderr
        assert "A's pane is alive" in alive.stderr
        self.answers["surface.input_state"] = None
        self.panes((CHILD_B, "B"))
        stranger = self.cli("revive", "A", extra=LAUNCH)
        assert stranger.returncode == REFUSED, stranger.stdout + stranger.stderr
        assert "only LEAD-X (its opener) or the lead revives A" in stranger.stderr
        assert self.read("state/seats.tsv") == before
        assert "surface.split" not in self.methods()
        self.panes((SURFACE, "LEAD-X"))
        revived = self.cli("revive", "A", "--timeout", "1", extra=LAUNCH)
        assert revived.returncode == NOT_CONFIRMED, revived.stdout + revived.stderr
        assert "REVIVING A on unit a" in revived.stdout
        rows = self.read("state/seats.tsv").splitlines()
        assert [row.split("\t")[1:3] for row in rows[-2:]] == [
            ["A", "close"],
            ["A", "open"],
        ]
        assert self.read("seats/A/REVIVE.md").endswith("the task of A\n")
        assert self.methods().count("surface.split") == 1

    def store_team(self, kind: str) -> Path:
        """Write a store team: lead LEAD of `kind` on LEAD_PANE, helper A, a plan."""
        store = self.tmp / "teams" / LEAD_PANE
        store.mkdir(parents=True)
        lead = ["2026-12-07T04:00:00Z", "LEAD", "lead", WORKSPACE, SURFACE, "-"]
        lead += [LEAD_PANE, "lead", "-", "-", "-", "-", kind, "-"]
        helper = ["2026-12-07T04:01:00Z", "A", "open", WORKSPACE, CHILD_A, "-"]
        helper += [STABLE_A, "-", "haiku", "-", "-", "LEAD", "claude", "a"]
        assert len(lead) == len(helper) == LEAD_CELLS
        rows = "\t".join(lead) + "\n" + "\t".join(helper) + "\n"
        _ = (store / "seats.tsv").write_text(rows, encoding="utf-8")
        _ = (store / "plan.md").write_text("# Ship it\n- [ ] one\n", encoding="utf-8")
        record = self.tmp / "teams" / "by-pane" / LEAD_PANE
        record.parent.mkdir(parents=True)
        _ = record.write_text(f"{LEAD_PANE}\t{store}\tLEAD\t-\n", encoding="utf-8")
        return store

    def test_adopt_takes_over_once_the_leads_agent_quit(self) -> None:
        """The owner's case: the lead's Claude quit, its pane still open.

        A fresh pane of the same workspace runs a bare `adopt`: it leads under the
        lead's name, the old pane's record is retired, and it gets plan, seats and
        units at once. Adopting again from it is refused.
        """
        store = self.store_team("claude")
        mine = {"CMUX_STABLE_SURFACE_ID": NEW_PANE, "CMUX_SURFACE_ID": CHILD_C}
        mine |= {"CMUX_WORKSPACE_ID": WORKSPACE}
        adopted = self.cli("adopt", team=[], extra=mine)
        assert adopted.returncode == 0, adopted.stdout + adopted.stderr
        assert f"ADOPTED team {LEAD_PANE} as LEAD" in adopted.stdout
        for line in ("leads a Vmux team", "# Ship it", "- A claude, parent LEAD"):
            assert line in adopted.stdout, adopted.stdout
        last = self.read("seats.tsv", root=store).splitlines()[-1].split("\t")
        assert [last[1], last[2], last[6]] == ["LEAD", "lead", NEW_PANE]
        teams = self.tmp / "teams"
        assert self.read(f"by-pane/{NEW_PANE}", root=teams).split("\t")[2] == "LEAD"
        assert not (teams / "by-pane" / LEAD_PANE).exists()
        again = self.cli("adopt", LEAD_PANE, team=[], extra=mine)
        assert again.returncode == REFUSED, again.stdout + again.stderr
        assert "this pane already leads the team" in again.stderr

    def test_adopt_is_refused_while_a_terminal_lead_answers(self) -> None:
        """A lead with no agent (a terminal): refused while its pane answers."""
        store = self.store_team("-")
        before = self.read("seats.tsv", root=store)
        mine = {"CMUX_STABLE_SURFACE_ID": NEW_PANE, "CMUX_SURFACE_ID": CHILD_C}
        elsewhere = mine | {"CMUX_WORKSPACE_ID": CHILD_B}
        lost = self.cli("adopt", team=[], extra=elsewhere)
        assert lost.returncode == REFUSED, lost.stdout + lost.stderr
        assert "no team was led from this workspace" in lost.stderr
        alive = self.cli("adopt", LEAD_PANE, team=[], extra=mine)
        assert alive.returncode == REFUSED, alive.stdout + alive.stderr
        assert "its pane still answers; close that pane first" in alive.stderr
        assert self.read("seats.tsv", root=store) == before
        self.answers["surface.input_state"] = None
        adopted = self.cli("adopt", LEAD_PANE, team=[], extra=mine)
        assert adopted.returncode == 0, adopted.stdout + adopted.stderr

    def adopt_waits_for_a_running_lead(self, kind: str, store: str) -> None:
        """Adopt is refused while the lead's `kind` session runs, then takes over.

        The live session is a record of the lead's pane in the kind's hook store
        (`<store>-hook-sessions.json`) whose process runs; build-5 judged a lead alive
        by a Claude session only, so a running Codex or agy lead was taken over.
        """
        team = self.store_team(kind)
        before = self.read("seats.tsv", root=team)
        hooks = self.tmp / "agent-hooks"
        hooks.mkdir()
        mine = {"CMUX_STABLE_SURFACE_ID": NEW_PANE, "CMUX_SURFACE_ID": CHILD_C}
        mine |= {"CMUX_WORKSPACE_ID": WORKSPACE}
        mine |= {"CMUX_AGENT_HOOK_STATE_DIR": str(hooks)}
        with subprocess.Popen(["/bin/sleep", "60"]) as lead:
            record = {"sessionId": "s-lead", "workspaceId": WORKSPACE, "pid": lead.pid}
            record |= {"surfaceId": SURFACE, "stableSurfaceId": LEAD_PANE}
            # The store prunes records past its age limit on read: they are of now.
            record |= {"startedAt": time.time(), "updatedAt": time.time()}
            sessions = json.dumps({"version": 1, "sessions": {"s-lead": record}})
            path = hooks / f"{store}-hook-sessions.json"
            _ = path.write_text(sessions, encoding="utf-8")
            alive = self.cli("adopt", LEAD_PANE, team=[], extra=mine)
            lead.kill()
        assert alive.returncode == REFUSED, alive.stdout + alive.stderr
        assert "agent still runs in its pane (session s-lead" in alive.stderr
        assert self.read("seats.tsv", root=team) == before
        adopted = self.cli("adopt", LEAD_PANE, team=[], extra=mine)
        assert adopted.returncode == 0, adopted.stdout + adopted.stderr

    def test_adopt_waits_for_a_running_codex_lead(self) -> None:
        """A Codex lead is alive while its Codex runs (unit 8)."""
        self.adopt_waits_for_a_running_lead("codex", "codex")

    def test_adopt_waits_for_a_running_agy_lead(self) -> None:
        """An agy lead is alive while its agy runs (unit 8)."""
        self.adopt_waits_for_a_running_lead("agy", "antigravity")


if __name__ == "__main__":
    _ = unittest.main()
