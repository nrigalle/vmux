"""Gates G1-G3 of `cmux team` (DESIGN.md section 3, unit 3) on a private fake app.

Each test is a counter-example the gate must refuse by name, exit 2, nothing written,
next to the case that must pass, so a gate that refuses everything fails too. The CLI is
CMUX_CLI_BIN; the hook store, team store and account pool point at empty temporary
folders, so no live session or pane is touched. CPU only: one CLI process per step,
well under a second each; two opens wait their 1 s brief timeout.
Run: CMUX_CLI_BIN=<cli> python3 -B tests/test_vmux_team_gates.py
"""

from __future__ import annotations

import os
import json
import time
import hashlib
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
HOUR_S = 3600
SEAT_FOLDERS = ("seats/A", "seats/B", "seats/LEAD-X", "seats/O")
SURFACE = "C69CEE0E-6FD0-43B9-BB2D-95537A12DDFD"
WORKSPACE = "4BD629BA-E63C-42B7-B557-8F13BFF09192"
CHILD_A = "0A0A0A0A-1111-4111-8111-111111111111"
CHILD_B = "0B0B0B0B-2222-4222-8222-222222222222"
CHILD_C = "0C0C0C0C-3333-4333-8333-333333333333"
SPLIT = {"surface_id": CHILD_C, "surface_ref": "surface:42"}
LAUNCH = {"CMUX_CLAUDE_WRAPPER_SHIM": "/usr/bin/true", "CMUX_WORKSPACE_ID": WORKSPACE}
TEAM_TOML = """[team]
name = "Test team"
lead = "LEAD-X"
[watch]
open_floor_percent = 0
"""


@final
class AppError:
    """An answer of the fake app that fails with this error code."""

    def __init__(self, code: str) -> None:
        """Keep the error code the reply carries."""
        self.code: str = code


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
        """Reply to each line: AppError fails with its code, None is not_found."""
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
            if isinstance(answer, AppError):
                reply["error"] = {"code": answer.code, "message": answer.code}
            elif answer is None:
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


def sha256(path: Path) -> str:
    """Give the sha256 of a file's bytes, lower-case hex."""
    return hashlib.sha256(path.read_bytes()).hexdigest()


@final
class GateTest(unittest.TestCase):
    """The gates of `report`, `ledger staged|cleared`, `open`, `floors` and `close`."""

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
        """Make the team folder (seats A, B, LEAD-X, O), its team file and the app."""
        self.tmp = Path(tempfile.mkdtemp(prefix="vgate-", dir="/tmp"))
        self.team = self.tmp / "team"
        for folder in ("briefs", "state", *SEAT_FOLDERS):
            (self.team / folder).mkdir(parents=True)
        self.config = self.tmp / "team.toml"
        header = f'[team]\nfolder = "{self.team}"\n'
        _ = self.config.write_text(TEAM_TOML.replace("[team]\n", header))
        # Unit 2: team messages ride the app's journal; this fake stores each one.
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
        seat: str = "A",
        config: bool = True,
        extra: dict[str, str] | None = None,
    ) -> subprocess.CompletedProcess[str]:
        """Run `cmux team <words>` on the fake app as `seat`, with empty stores."""
        keep = ("PATH", "HOME", "TMPDIR", "USER", "LANG")
        environment = {key: os.environ[key] for key in keep if key in os.environ}
        environment |= (extra or {}) | {
            "TEAM_SEAT": seat,
            "CMUX_CLI_SENTRY_DISABLED": "1",
            "VMUX_TEAMS_DIR": str(self.tmp / "teams"),
            "VMUX_CLAUDE_ACCOUNTS_DIR": str(self.tmp / "accounts"),
            "CMUX_CLAUDE_HOOK_STATE_PATH": str(self.tmp / "hooks.json"),
        }
        named = ["--config", str(self.config)]
        team = named if config else ["--folder", str(self.team)]
        command = [os.environ["CMUX_CLI_BIN"], "--socket", str(self.tmp / "app.sock")]
        return subprocess.run(
            [*command, "team", words[0], *team, *words[1:]],
            env=environment,
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )

    def methods(self) -> list[str]:
        """List the methods the CLI asked the fake app, in order."""
        return list(self.app.methods) if self.app else []

    def write(self, relative: str, text: str) -> Path:
        """Write a file under the team folder and give its path."""
        path = self.team / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        _ = path.write_text(text, encoding="utf-8")
        return path

    def read(self, relative: str) -> str:
        """Read a file under the team folder, empty when it does not exist."""
        path = self.team / relative
        return path.read_text(encoding="utf-8") if path.exists() else ""

    def ledger(self) -> str:
        """Read the team's ledger text."""
        return self.read("state/ledger.tsv")

    def spec(self) -> None:
        """Open unit u1 as the lead: built by A, checked by B, landed by nobody."""
        note = "builder=A checkers=B lander=- r"
        opened = self.cli("ledger", "u1", "spec", "-", "-", note, seat="LEAD-X")
        assert opened.returncode == 0, opened.stderr

    def stage(self, proof: str) -> subprocess.CompletedProcess[str]:
        """Stage unit u1 at a fixed hash with the given proof, as A."""
        return self.cli("ledger", "u1", "staged", "abc1234", proof, "done")

    def register(self, seat: str, parent: str = "-", surface: str = SURFACE) -> None:
        """Write an open registry line for a seat on a fake pane."""
        cells = ["2026-12-06T12:00:00Z", seat, "open", WORKSPACE, surface]
        cells += ["surface:7", "-", "builder", "claude-opus-5-5", "1", "s-1", parent]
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

    # MARK: G1 done

    def test_g1_report_stages_its_report_with_the_hash(self) -> None:
        """`report`: refused without REPORT.md; then staged at its sha256, cleared."""
        self.spec()
        before = self.ledger()
        missing = self.cli("report")
        assert missing.returncode == REFUSED, missing.stdout + missing.stderr
        assert "seats/A/REPORT.md first" in missing.stderr
        assert self.ledger() == before
        report = self.write("seats/A/REPORT.md", "PROVED\n- the gate refuses\n")
        digest = sha256(report)
        staged = self.cli("report")
        assert staged.returncode == 0, staged.stdout + staged.stderr
        assert f"LOGGED u1 staged {digest}; told: B" in staged.stdout
        row = self.ledger().splitlines()[-1].split("\t")
        written = ["staged", digest, "seats/A/REPORT.md", f"report sha256={digest}"]
        assert row[3:] == written, row
        assert f"staged at {digest} by A" in self.read("seats/B/MAILBOX.md")
        cleared = self.cli("ledger", "u1", "cleared", digest, seat="B")
        assert cleared.returncode == 0, cleared.stderr

    def test_g1_stage_without_a_good_proof_writes_nothing(self) -> None:
        """No proof, an empty, foreign or stale one: refused, nothing written."""
        self.spec()
        assert self.cli("ledger", "u1", "start").returncode == 0
        before = self.ledger()
        cases = {
            "-": "staged needs a proof file of A's",
            "seats/A/empty.log": "is empty",
            "seats/B/notes.md": "lies outside A's folders",
            "seats/A/old.log": "before unit u1 started",
        }
        _ = self.write("seats/A/empty.log", "")
        _ = self.write("seats/B/notes.md", "B's words\n")
        old = self.write("seats/A/old.log", "an earlier run\n")
        past = time.time() - HOUR_S
        os.utime(old, (past, past))
        for proof, words in cases.items():
            refused = self.stage(proof)
            assert refused.returncode == REFUSED, (proof, refused.stdout)
            assert words in refused.stderr, (proof, refused.stderr)
        assert self.ledger() == before
        _ = self.write("seats/A/run.log", "PROVED\n")
        assert self.stage("seats/A/run.log").returncode == 0

    def test_g1_clear_after_the_proof_changed_is_refused(self) -> None:
        """A proof edited after staging holds the clear until it is staged again."""
        self.spec()
        report = self.write("seats/A/REPORT.md", "PROVED\n- one\n")
        assert self.stage("seats/A/REPORT.md").returncode == 0
        assert f"sha256={sha256(report)}" in self.ledger().splitlines()[-1]
        _ = report.write_text("PROVED\n- one, then edited\n", encoding="utf-8")
        before = self.ledger()
        clear = ("ledger", "u1", "cleared", "abc1234")
        refused = self.cli(*clear, seat="B")
        assert refused.returncode == REFUSED
        changed = "the staged proof seats/A/REPORT.md changed since staging"
        assert changed in refused.stderr, refused.stderr
        assert self.ledger() == before
        assert self.stage("seats/A/REPORT.md").returncode == 0
        passed = self.cli(*clear, seat="B")
        assert passed.returncode == 0, passed.stderr

    def test_g1_the_work_folder_kept_at_open_counts(self) -> None:
        """A seat opened with --cwd stages a proof from it; from elsewhere: refused."""
        work = self.tmp / "work"
        elsewhere = self.tmp / "elsewhere"
        work.mkdir()
        elsewhere.mkdir()
        _ = self.write("briefs/R3.md", "build the thing\n")
        self.answers["surface.split"] = SPLIT
        start = ("open", "R3", "--cwd", str(work), "--timeout", "1")
        opened = self.cli(*start, seat="O", extra=LAUNCH)
        assert opened.returncode == NOT_CONFIRMED, opened.stdout + opened.stderr
        assert self.read("state/workdirs/R3").strip() == str(work)
        _ = (elsewhere / "x.log").write_text("x\n", encoding="utf-8")
        _ = (work / "proof.log").write_text("PROVED\n", encoding="utf-8")
        stage = ("ledger", "r3", "staged", "abc1234")
        outside = self.cli(*stage, str(elsewhere / "x.log"), seat="R3")
        assert outside.returncode == REFUSED, outside.stdout + outside.stderr
        assert "lies outside R3's folders" in outside.stderr
        inside = self.cli(*stage, str(work / "proof.log"), seat="R3")
        assert inside.returncode == 0, inside.stdout + inside.stderr

    # MARK: G2 open

    def test_g2_an_empty_brief_opens_no_pane(self) -> None:
        """A brief with only blanks is refused before any split."""
        _ = self.write("briefs/NEW.md", "  \n\n")
        refused = self.cli("open", "NEW", seat="O", extra=LAUNCH)
        assert refused.returncode == REFUSED, refused.stdout + refused.stderr
        assert "briefs/NEW.md is empty: write the task in it first" in refused.stderr
        assert "surface.split" not in self.methods()

    def test_g2_a_name_whose_pane_is_not_proven_gone_holds(self) -> None:
        """TEAM-REVIEW 5: the app times out on R3's pane: no second agent starts."""
        self.register("R3", surface=CHILD_C)
        _ = self.write("briefs/R3.md", "build the thing\n")
        self.answers["surface.split"] = SPLIT
        self.answers["surface.input_state"] = AppError("timeout")
        again = ("open", "R3", "--timeout", "1")
        held = self.cli(*again, seat="O", extra=LAUNCH)
        assert held.returncode == REFUSED, held.stdout + held.stderr
        assert "its recorded pane surface:7 is not proven gone" in held.stderr
        assert "surface.split" not in self.methods()
        self.answers["surface.input_state"] = None
        gone = self.cli(*again, seat="O", extra=LAUNCH)
        assert gone.returncode == NOT_CONFIRMED, gone.stdout + gone.stderr
        assert self.methods().count("surface.split") == 1

    def test_g2_floors_take_the_teams_setting_else_ten_percent(self) -> None:
        """`floors`: [floors] disk_gib raises the disk floor; no team file: 10 %."""
        floor = self.config.read_text() + "[floors]\ndisk_gib = 1000000\n"
        _ = self.config.write_text(floor, encoding="utf-8")
        disk = self.cli("floors")
        assert disk.returncode == REFUSED, disk.stdout + disk.stderr
        assert "below the 1000000 GiB floor" in disk.stderr
        default = self.cli("floors", config=False)
        said = default.stdout + default.stderr
        assert "(floor 10 %)" in said or "it must be above the 10 % floor" in said, said

    # MARK: G3 close

    def test_g3_handoff_md_is_the_hand_off(self) -> None:
        """The design's HANDOFF.md lets a seat close; no HANDOVER.md is needed."""
        self.register("A")
        _ = self.write("seats/A/HANDOFF.md", "state: done\n")
        closed = self.cli("close", "A")
        assert closed.returncode == 0, closed.stdout + closed.stderr

    def test_g3_only_the_opener_closes_then_the_lead(self) -> None:
        """TEAM-REVIEW 8: the lead is refused on A's child B until A is closed."""
        self.register("A", parent="LEAD-X", surface=CHILD_A)
        self.register("B", parent="A", surface=CHILD_B)
        _ = self.write("seats/A/HANDOFF.md", "done\n")
        _ = self.write("seats/B/HANDOFF.md", "done\n")
        self.panes((SURFACE, "LEAD-X"))
        refused = self.cli("close", "B", seat="LEAD-X")
        assert refused.returncode == REFUSED, refused.stdout
        reason = "B was opened by A, not by LEAD-X: only A's pane closes it, "
        assert reason + "or LEAD-X's once A is closed" in refused.stderr
        assert "surface.close" not in self.methods()
        first = self.cli("close", "A", seat="LEAD-X")
        assert first.returncode == 0, first.stdout + first.stderr
        orphan = self.cli("close", "B", seat="LEAD-X")
        assert orphan.returncode == 0, orphan.stdout + orphan.stderr

    def test_g3_force_is_the_openers_and_logged(self) -> None:
        """--force passes the guards for the opener only, and leaves a log line."""
        self.register("B", parent="A", surface=CHILD_B)
        self.panes((CHILD_C, "STRANGER"))
        stranger = self.cli("close", "B", "--force", seat="STRANGER")
        assert stranger.returncode == REFUSED, stranger.stdout
        assert "only A's pane closes it" in stranger.stderr
        self.panes((CHILD_A, "A"))
        guarded = self.cli("close", "B", seat="A")
        assert guarded.returncode == REFUSED
        assert "HANDOFF.md is missing or empty" in guarded.stderr
        forced = self.cli("close", "B", "--force", seat="A")
        assert forced.returncode == 0, forced.stdout + forced.stderr
        assert "forced past: B not closed: seats/B/HANDOFF.md" in forced.stdout
        log = self.read("state/team-force.log")
        assert "FORCED close B by A: past B not closed" in log


if __name__ == "__main__":
    _ = unittest.main()
