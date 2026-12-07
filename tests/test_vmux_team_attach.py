"""`cmux team attach` and `cmux team detach` on a private fake app.

A folder team run by its own scripts (team.toml, state/ledger.tsv, seat folders)
is attached from the app's pane tree: the lead and seat panes are mapped by
workspace name and pane title, every Vmux file goes to the team store, and the
team folder is never written (checked by content hashes before and after).
Attach twice changes nothing; detach puts the store back as it was. Refusals
(no team file, no workspace of the team's name, a lead pane without a stable
id) exit 2 with the reason and write nothing. The team store, hook store and
account pool are empty temporary folders, so no live pane or team is touched.
CPU only: one CLI process a step, well under a second each.
Run: CMUX_CLI_BIN=<cli> python3 -B tests/test_vmux_team_attach.py
"""

from __future__ import annotations

import os
import json
import hashlib
import tempfile
import unittest
import threading
import subprocess
import socketserver

from pathlib import Path
from typing import cast, final, override

REFUSED = 2
WORKSPACE = "4BD629BA-E63C-42B7-B557-8F13BFF09192"
OTHER_WORKSPACE = "5CE73ACB-F74D-43C8-CC28-9024C00A1A93"
STABLE = {
    "LEAD-A": "1EAD1EAD-0000-4000-8000-000000000001",
    "B1": "B1B1B1B1-0000-4000-8000-000000000002",
    "B2": "B2B2B2B2-0000-4000-8000-000000000003",
}
# Every event the folder teams write, the extra ones (landed, decide, decided,
# dropped) included: attach must read this ledger as it is.
LEDGER_ROWS = (
    ("07:00", "u1", "LEAD-A", "spec", "-", "-", "builder=B1 checkers=B2 first"),
    ("07:01", "u1", "B1", "start", "-", "-", "-"),
    ("07:02", "u1", "B1", "staged", "abc123", "seats/B1/RESULT.md", "one line"),
    ("07:03", "u1", "B2", "cleared", "abc123", "-", "ok"),
    ("07:04", "u1", "LEAD-A", "landed", "abc123", "-", "in main"),
    ("07:05", "u2", "LEAD-A", "spec", "-", "-", "builder=B2 checkers=LEAD-A two"),
    ("07:06", "u2", "B2", "decide", "-", "-", "which way?"),
    ("07:07", "u2", "LEAD-A", "decided", "-", "-", "this way"),
    ("07:08", "u3", "LEAD-A", "spec", "-", "-", "builder=B1 checkers=LEAD-A three"),
    ("07:09", "u3", "LEAD-A", "dropped", "-", "-", "not needed"),
)
LEDGER = "".join(
    "\t".join((f"2026-12-07T{row[0]}:00Z", *row[1:])) + "\n" for row in LEDGER_ROWS
)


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


def surface(title: str, ref: int, *, stable: bool = True) -> dict[str, object]:
    """Build one terminal pane titled `title`, with its stable id when `stable`."""
    pane: dict[str, object] = {
        "id": f"0000{ref:04d}-0000-4000-8000-00000000{ref:04d}",
        "ref": f"surface:{ref}",
        "title": title,
        "type": "terminal",
    }
    if stable and title in STABLE:
        pane["stable_surface_id"] = STABLE[title]
    return {"surfaces": [pane]}


def tree(*, stable: bool = True) -> dict[str, object]:
    """Build the app's tree.

    The team's workspace holds the lead, two seats, a notes pane and a seat
    without a folder; another workspace has a pane titled like a seat, which
    must not count.
    """
    team = [
        surface("LEAD-A", 1, stable=stable),
        surface("B1", 2, stable=stable),
        surface("B2", 3, stable=stable),
        surface("notes", 4),
        surface("B9", 5),
    ]
    workspaces = [
        {"id": WORKSPACE, "title": "Demo team", "panes": team},
        {"id": OTHER_WORKSPACE, "title": "Elsewhere", "panes": [surface("B1", 6)]},
    ]
    return {"windows": [{"workspaces": workspaces}]}


def hashes(folder: Path) -> dict[str, str]:
    """Hash every file under `folder` by relative path (folder times left out)."""
    if not folder.exists():
        return {}
    found: dict[str, str] = {}
    for path in sorted(folder.rglob("*")):
        if path.is_file():
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            found[str(path.relative_to(folder))] = digest
    return found


@final
class AttachTest(unittest.TestCase):
    """Attach maps, repeats as a no-op, leaves the folder alone; detach undoes it."""

    def __init__(self, method: str = "runTest") -> None:
        """Declare the fixture; setUp fills it for each test."""
        super().__init__(method)
        self.tmp: Path = Path()
        self.team: Path = Path()
        self.root: Path = Path()
        self.config: Path = Path()
        self.answers: dict[str, object] = {}
        self.app: FakeApp | None = None
        self.thread: threading.Thread | None = None

    @override
    def setUp(self) -> None:
        """Make the folder team (lead LEAD-A, seats B1, B2), its team file, the app."""
        self.tmp = Path(tempfile.mkdtemp(prefix="vattach-", dir="/tmp"))
        self.team = self.tmp / "team"
        for folder in ("state", "seats/LEAD-A", "seats/B1", "seats/B2"):
            (self.team / folder).mkdir(parents=True)
        _ = (self.team / "state/ledger.tsv").write_text(LEDGER)
        _ = (self.team / "state/ledger.lock").write_text("")
        _ = (self.team / "seats/B1/MAILBOX.md").write_text(
            "07:01:00Z from LEAD-A | go\n"
        )
        _ = (self.team / "CLAUDE.md").write_text("# Team rules\n")
        self.config = self.team / "team.toml"
        head = '[team]\nname = "Demo team"\nlead = "LEAD-A"\n'
        _ = self.config.write_text(head + f'folder = "{self.team}"\n')
        (self.tmp / "elsewhere").mkdir()
        self.root = self.tmp / "teams"
        self.answers = {"system.tree": tree()}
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
        self, *words: str, config: Path | None = None
    ) -> subprocess.CompletedProcess[str]:
        """Run `cmux team <words> --config <file>` on the fake app and stores."""
        keep = ("PATH", "HOME", "TMPDIR", "USER", "LANG")
        environment = {key: os.environ[key] for key in keep if key in os.environ}
        environment |= {
            "CMUX_CLI_SENTRY_DISABLED": "1",
            "VMUX_TEAMS_DIR": str(self.root),
            "VMUX_CLAUDE_ACCOUNTS_DIR": str(self.tmp / "accounts"),
            "CMUX_CLAUDE_HOOK_STATE_PATH": str(self.tmp / "hooks.json"),
        }
        chosen = ["--config", str(config or self.config)]
        command = [os.environ["CMUX_CLI_BIN"], "--socket", str(self.tmp / "app.sock")]
        return subprocess.run(
            [*command, "team", words[0], *chosen, *words[1:]],
            env=environment,
            cwd=str(self.tmp / "elsewhere"),
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )

    def records(self) -> dict[str, list[str]]:
        """Read the store's by-pane records: stable id, then its cells."""
        folder = self.root / "by-pane"
        if not folder.exists():
            return {}
        return {
            path.name: path.read_text().strip().split("\t") for path in folder.iterdir()
        }

    def test_attach_maps_repeats_and_detaches(self) -> None:
        """Attach maps lead and seats, folder untouched; again no-op; detach undoes."""
        folder_before = hashes(self.team)
        attached = self.cli("attach")
        assert attached.returncode == 0, attached.stdout + attached.stderr
        assert "ATTACHED Demo team" in attached.stdout
        assert "ALREADY" not in attached.stdout
        assert "B9 surface:5: no seat folder seats/B9" in attached.stdout
        assert "no plan file yet" in attached.stdout
        records = self.records()
        assert set(records) == set(STABLE.values()), records
        seats = {cells[2]: cells[3] for cells in records.values()}
        assert seats == {"LEAD-A": "-", "B1": "LEAD-A", "B2": "LEAD-A"}, seats
        assert hashes(self.team) == folder_before

        store_before = hashes(self.root)
        again = self.cli("attach")
        assert again.returncode == 0, again.stdout + again.stderr
        assert "ALREADY ATTACHED Demo team" in again.stdout
        assert hashes(self.root) == store_before

        status = self.cli("status")
        assert status.returncode == 0, status.stdout + status.stderr
        assert "(attached), lead LEAD-A" in status.stdout, status.stdout
        assert "VMUX TEAM plan: no plan file yet" in status.stdout, status.stdout

        detached = self.cli("detach")
        assert detached.returncode == 0, detached.stdout + detached.stderr
        assert "DETACHED Demo team: 3 pane records removed" in detached.stdout
        assert hashes(self.root) == {}
        assert hashes(self.team) == folder_before
        assert "NOT ATTACHED" in self.cli("detach").stdout

    def test_refusals_name_the_reason_and_write_nothing(self) -> None:
        """No team file, no workspace of its name, a lead with no stable id: exit 2."""
        missing = self.cli("attach", config=self.tmp / "nowhere.toml")
        assert missing.returncode == REFUSED, missing.stdout + missing.stderr
        assert "no readable team file" in missing.stderr

        renamed = self.tmp / "renamed.toml"
        _ = renamed.write_text(self.config.read_text().replace("Demo", "Gone"))
        unknown = self.cli("attach", config=renamed)
        assert unknown.returncode == REFUSED, unknown.stdout + unknown.stderr
        assert "no workspace is named exactly 'Gone team'" in unknown.stderr

        self.answers["system.tree"] = tree(stable=False)
        older = self.cli("attach")
        assert older.returncode == REFUSED, older.stdout + older.stderr
        assert "the lead pane 'LEAD-A' cannot be mapped" in older.stderr
        assert hashes(self.root) == {}


if __name__ == "__main__":
    _ = unittest.main()
