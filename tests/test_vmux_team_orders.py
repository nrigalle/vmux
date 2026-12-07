#!/usr/bin/env python3
"""Exercise team orders (unit 2): send, ask, ledger hand-offs, the nudge, on a fake app.

The fake app keeps an agent message journal (agent.message.send and .list), a prompt box
whose state each test sets, and an event stream that emits the agent's prompt event when
Enter is pressed on a pane told to answer. Each test is a counter-example to the typed
delivery it replaces: a message rides the journal and is never typed, the nudge line is
typed once a batch and never over a draft, at most two Enter presses, and a seat with an
unread order does not close. The CLI is CMUX_CLI_BIN; stores sit in a temporary folder.
Cost: one CLI process per step, under a second each; the nudge waits are cut to
NUDGE_WAIT_S by CMUX_TEAM_NUDGE_WAIT_S. CPU only: file and socket work.
"""

from __future__ import annotations

import os
import json
import tempfile
import unittest
import threading
import subprocess
import socketserver

from pathlib import Path
from typing import cast, final, override

NUDGE_LINE = "vmux: read your orders"
NUDGE_WAIT_S = "1"
SURFACE_A = "C69CEE0E-6FD0-43B9-BB2D-95537A12DDFD"
SURFACE_B = "0B0B0B0B-2222-4222-8222-222222222222"
SURFACE_LEAD = "0A0A0A0A-1111-4111-8111-111111111111"
WORKSPACE = "4BD629BA-E63C-42B7-B557-8F13BFF09192"
TEAM_TOML = """[team]
name = "Order team"
lead = "LEAD-X"
[watch]
open_floor_percent = 0
"""

Row = dict[str, object]


@final
class FakeJournalApp(socketserver.ThreadingUnixStreamServer):
    """A Unix socket keeping a message journal; other methods answer from a table."""

    daemon_threads: bool = True

    def __init__(self, path: str) -> None:
        """Bind the socket with an empty journal, an empty box and no events."""
        super().__init__(path, FakeJournalHandler)
        self.lock: threading.Lock = threading.Lock()
        self.answers: dict[str, object] = {}
        self.requests: list[tuple[str, Row]] = []
        self.messages: list[Row] = []
        self.events: list[Row] = []
        # Panes whose agent submits on Enter: the drain hook then delivers their queue.
        self.answering: set[str] = set()
        # The app's order check: None passes; a string is the reason it refuses.
        self.order_refusal: str | None = None

    def handle_send(self, params: Row) -> Row:
        """Store a message as the app does: queued, the kind kept or made a note."""
        check: str | None = None
        kind = str(params.get("kind") or "")
        if kind in {"order", "stop"}:
            check = self.order_refusal or "checked"
            kind = kind if self.order_refusal is None else "note"
        message: Row = {
            "id": f"m{len(self.messages) + 1:04d}-0000-0000",
            "recipient_surface_id": str(params["target"]).upper(),
            "sender_name": params.get("from"),
            "body": params["body"],
            "kind": kind or None,
            "team": params.get("team"),
            "state": "queued",
        }
        self.messages.append(message)
        return {**message, "order_check": check} if check else dict(message)

    def handle_list(self, params: Row) -> Row:
        """List messages for a surface and states, newest first."""
        surface = str(params.get("surface") or "").upper()
        raw = params.get("state")
        states = (
            {str(raw)} if isinstance(raw, str) else set(cast("list[str]", raw or []))
        )
        rows = [
            row
            for row in reversed(self.messages)
            if (not surface or row["recipient_surface_id"] == surface)
            and (not states or row["state"] in states)
        ]
        return {"messages": rows}

    def handle_key(self, params: Row) -> Row:
        """Press a key: an answering pane submits, and its hook drains its queue."""
        surface = str(params.get("surface_id") or "").upper()
        if surface in self.answering:
            seq = len(self.events) + 1
            payload = {"surface_id": surface, "prompt_length": len(NUDGE_LINE)}
            event = {"type": "event", "name": "agent.hook.UserPromptSubmit"}
            self.events.append({**event, "seq": seq, "payload": payload})
            for row in self.messages:
                if row["recipient_surface_id"] == surface and row["state"] == "queued":
                    row["state"] = "delivered"
        return {}


class FakeJournalHandler(socketserver.StreamRequestHandler):
    """One CLI connection: a JSON request a line, a JSON reply or stream frames."""

    @override
    def handle(self) -> None:
        """Reply to each line; a non-JSON line (a handshake) gets OK."""
        app = cast("FakeJournalApp", self.server)
        for raw in self.rfile:
            if not raw.startswith(b"{"):
                _ = self.wfile.write(b"OK\n")
                continue
            request = cast("Row", json.loads(raw))
            method = str(request["method"])
            params = cast("Row", request.get("params") or {})
            with app.lock:
                app.requests.append((method, params))
                if method == "events.stream":
                    self.stream(app, params)
                    return
                result = self.answer(app, method, params)
            reply: Row = {"id": request["id"], "ok": result is not None}
            if result is None:
                reply["error"] = {"code": "not_found", "message": f"{method} refused"}
            else:
                reply["result"] = result
            _ = self.wfile.write(json.dumps(reply).encode() + b"\n")

    @staticmethod
    def answer(app: FakeJournalApp, method: str, params: Row) -> object:
        """Route one request to the journal or the answer table."""
        if method == "agent.message.send":
            return app.handle_send(params)
        if method == "agent.message.list":
            return app.handle_list(params)
        if method == "surface.send_key":
            return app.handle_key(params)
        return app.answers.get(method, {})

    def stream(self, app: FakeJournalApp, params: Row) -> None:
        """Answer events.stream: an ack, then the events after the cursor."""
        after = int(cast("int", params.get("after_seq") or 0))
        has_cursor = "after_seq" in params
        events = [row for row in app.events if cast("int", row["seq"]) > after]
        events = events if has_cursor else []
        latest = len(app.events)
        ack = {
            "type": "ack",
            "replay_count": len(events),
            "resume": {"latest_seq": latest},
        }
        lines = [json.dumps(ack)] + [json.dumps(event) for event in events]
        _ = self.wfile.write(("\n".join(lines) + "\n").encode())


@final
class TeamOrdersTest(unittest.TestCase):
    """Team orders against the fake journal app and a temporary team folder."""

    def __init__(self, method: str = "runTest") -> None:
        """Declare the fixture; setUp fills it for each test."""
        super().__init__(method)
        self.tmp: Path = Path()
        self.team: Path = Path()
        self.config: Path = Path()
        self.app: FakeJournalApp | None = None
        self.thread: threading.Thread | None = None

    @override
    def setUp(self) -> None:
        """Make the team folder (seats A, B, LEAD-X), the team file and the fake app."""
        self.tmp = Path(tempfile.mkdtemp(prefix="vorders-", dir="/tmp"))
        self.team = self.tmp / "team"
        for folder in ("briefs", "state", "seats/A", "seats/B", "seats/LEAD-X"):
            (self.team / folder).mkdir(parents=True)
        self.config = self.tmp / "team.toml"
        folder = f'[team]\nfolder = "{self.team}"\n'
        text = TEAM_TOML.replace("[team]\n", folder)
        _ = self.config.write_text(text, encoding="utf-8")
        self.app = FakeJournalApp(str(self.tmp / "app.sock"))
        self.app.answers["surface.input_state"] = {"state": "empty", "agent": True}
        self.idle("A", "B", "LEAD-X")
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

    @property
    def fake(self) -> FakeJournalApp:
        """The running fake app."""
        assert self.app is not None
        return self.app

    def cli(
        self, *words: str, seat: str = "LEAD-X"
    ) -> subprocess.CompletedProcess[str]:
        """Run the CLI on the fake socket as `seat`, with the team file."""
        keep = ("PATH", "HOME", "TMPDIR", "USER", "LANG")
        environment = {key: os.environ[key] for key in keep if key in os.environ}
        environment |= {
            "TEAM_SEAT": seat,
            "CMUX_CLI_SENTRY_DISABLED": "1",
            "CMUX_TEAM_NUDGE_WAIT_S": NUDGE_WAIT_S,
            "VMUX_TEAMS_DIR": str(self.tmp / "teams"),
            "VMUX_CLAUDE_ACCOUNTS_DIR": str(self.tmp / "accounts"),
            "CMUX_CLAUDE_HOOK_STATE_PATH": str(self.tmp / "hooks.json"),
        }
        command = [os.environ["CMUX_CLI_BIN"], "--socket", str(self.tmp / "app.sock")]
        command += ["team", words[0], "--config", str(self.config), *words[1:]]
        return subprocess.run(
            command,
            env=environment,
            capture_output=True,
            text=True,
            timeout=60,
            check=False,
        )

    def register(
        self, seat: str, surface: str, parent: str = "-", kind: str = "claude"
    ) -> None:
        """Write an open 14-column registry row for a seat on a fake pane."""
        cells = [
            "2026-12-06T12:00:00Z",
            seat,
            "open",
            WORKSPACE,
            surface,
            "surface:7",
            "-",
        ]
        cells += ["builder", "claude-opus-5-5", "1", "s-1", parent, kind, "-"]
        with (self.team / "state" / "seats.tsv").open("a", encoding="utf-8") as book:
            _ = book.write("\t".join(cells) + "\n")

    def idle(self, *seats: str) -> None:
        """Answer system.agent_status with every given seat's pane idle."""
        panes = {"A": SURFACE_A, "B": SURFACE_B, "LEAD-X": SURFACE_LEAD}
        rows = [{"surface_id": panes[seat], "state": "idle"} for seat in seats]
        self.fake.answers["system.agent_status"] = {"surfaces": rows}

    def methods(self) -> list[str]:
        """List the methods the CLI asked the fake app, in order."""
        return [method for method, _ in self.fake.requests]

    def sent(self) -> list[Row]:
        """List the params of every agent.message.send request."""
        return [
            params
            for method, params in self.fake.requests
            if method == "agent.message.send"
        ]

    def typed(self) -> list[str]:
        """List the text of every terminal.paste request."""
        pastes = [
            params
            for method, params in self.fake.requests
            if method == "terminal.paste"
        ]
        return [str(params["text"]) for params in pastes]

    def enters(self) -> int:
        """Count the Enter presses the CLI sent."""
        keys = [
            params
            for method, params in self.fake.requests
            if method == "surface.send_key"
        ]
        return sum(1 for params in keys if params.get("key") == "enter")

    def queue(self, surface: str, body: str = "queued order") -> None:
        """Put one queued team message for a pane in the fake journal."""
        team = str(self.team.resolve())
        _ = self.fake.handle_send(
            {"target": surface, "body": body, "kind": "note", "team": team}
        )

    def test_send_rides_the_journal_and_is_never_typed(self) -> None:
        """A lead's send is one journal order, never typed; both exports."""
        self.register("A", SURFACE_A, parent="LEAD-X")
        done = self.cli("send", "A", "run", "the", "live", "check")
        assert done.returncode == 0, done.stdout + done.stderr
        assert (
            "SENT A: message m0001-00 queued (order; sender pane checked)"
            in done.stdout
        )
        [params] = self.sent()
        assert params["target"] == SURFACE_A
        assert params["body"] == "run the live check"
        assert params["kind"] == "order"
        assert params["from"] == "LEAD-X"
        assert Path(str(params["team"])).resolve() == self.team.resolve()
        assert self.typed() == []
        assert self.enters() == 0
        mailbox = (self.team / "seats" / "A" / "MAILBOX.md").read_text()
        assert mailbox.endswith(" from LEAD-X | run the live check | -\n"), mailbox
        orders = (self.team / "seats" / "A" / "ORDERS.md").read_text()
        assert (
            "order from LEAD-X (message m0001-0000-0000)\nrun the live check\n"
            in orders
        )
        # The scripts' read mark covers the exported line: their sweep never types it.
        checkpoint = (self.team / "state" / "ping-locks" / "A.json").read_text()
        assert json.loads(checkpoint)["confirmed"]["lines"] == 1

    def test_an_order_the_app_refuses_is_said_to_be_a_note(self) -> None:
        """The app's refused order check is shown; the message still went as a note."""
        self.register("A", SURFACE_A, parent="B")
        self.fake.order_refusal = (
            "the sender (LEAD-X) is neither A's parent (B) nor the lead"
        )
        done = self.cli("send", "A", "--kind", "order", "do", "it")
        assert done.returncode == 0, done.stdout + done.stderr
        assert (
            "(note; sent as a note, the order header was refused: the sender"
            in done.stdout
        )
        bad = self.cli("send", "A", "--kind", "command", "do", "it")
        assert bad.returncode == 1
        assert "--kind must be note, order, ask, blocked or stop" in bad.stdout
        assert len(self.sent()) == 1

    def test_ask_goes_to_the_parent_else_the_lead(self) -> None:
        """An ask goes to the asker's opener, else to the lead; nothing is typed."""
        self.register("LEAD-X", SURFACE_LEAD)
        self.register("B", SURFACE_B, parent="LEAD-X")
        self.register("A", SURFACE_A, parent="B")
        asked = self.cli(
            "ask",
            "which",
            "branch?",
            "base",
            "or",
            "stack;",
            "I",
            "pick",
            "stack",
            seat="A",
        )
        assert asked.returncode == 0, asked.stdout + asked.stderr
        assert "ASKED B: message" in asked.stdout
        top = self.cli("ask", "may", "I", "push?", seat="B")
        assert top.returncode == 0, top.stdout + top.stderr
        assert [(p["target"], p["kind"], p["from"]) for p in self.sent()] == [
            (SURFACE_B, "ask", "A"),
            (SURFACE_LEAD, "ask", "B"),
        ]
        assert self.typed() == []

    def test_nudge_is_typed_once_a_batch_and_drains_by_the_hook(self) -> None:
        """A Codex seat: one nudge line, one Enter; its prompt drains the queue."""
        self.register("A", SURFACE_A, parent="LEAD-X", kind="codex")
        self.fake.answering.add(SURFACE_A)
        done = self.cli("send", "A", "please", "rebase")
        assert done.returncode == 0, done.stdout + done.stderr
        assert "NUDGED A: typed `vmux: read your orders` once" in done.stdout
        assert self.typed() == [NUDGE_LINE]
        assert self.enters() == 1
        # The body went by the drain hook, never typed.
        assert all("rebase" not in text for text in self.typed())
        assert self.fake.messages[0]["state"] == "delivered"
        again = self.cli("deliver", "A")
        assert again.returncode == 0
        assert "NOTHING NEW A" in again.stdout
        # Queued again but this batch was nudged already (the agent did not answer).
        self.fake.answering.clear()
        self.queue(SURFACE_A)
        first = self.cli("deliver", "A")
        second = self.cli("deliver", "A")
        assert "WAKE-FAILED A" in first.stdout, first.stdout
        assert "ALREADY NUDGED A" in second.stdout, second.stdout
        assert self.typed() == [NUDGE_LINE, NUDGE_LINE]

    def test_nothing_is_typed_over_a_draft_or_a_dialog(self) -> None:
        """A person's draft or a dialog holds the nudge: nothing typed; it waits."""
        self.register("A", SURFACE_A, parent="LEAD-X", kind="codex")
        self.fake.answers["surface.input_state"] = {
            "state": "draft",
            "agent": True,
            "draft_length": 9,
        }
        done = self.cli("send", "A", "rebase")
        assert done.returncode == 0, done.stdout + done.stderr
        assert (
            "HELD A: draft in its box; nothing typed, 1 message(s) wait" in done.stdout
        )
        self.fake.answers["surface.input_state"] = {"state": "dialog", "agent": True}
        held = self.cli("deliver", "A")
        assert "HELD A: dialog in its box" in held.stdout
        assert self.typed() == []
        assert self.enters() == 0
        assert self.fake.messages[0]["state"] == "queued"

    def test_nudge_presses_enter_at_most_twice(self) -> None:
        """No prompt event: one more Enter while the box holds the line, then fail."""
        self.register("A", SURFACE_A, parent="LEAD-X", kind="codex")
        self.queue(SURFACE_A)
        box = {"state": "draft", "agent": True, "draft_length": len(NUDGE_LINE)}
        self.fake.answers["surface.read_text"] = {"text": f"\u203a {NUDGE_LINE}\n"}
        # The box is empty when the nudge looks first, then holds the typed line.
        self.fake.answers["surface.input_state"] = {"state": "empty", "agent": True}
        threading.Timer(
            0.3, self.fake.answers.__setitem__, ("surface.input_state", box)
        ).start()
        failed = self.cli("deliver", "A")
        assert failed.returncode == 1, failed.stdout + failed.stderr
        assert (
            "WAKE-FAILED A: typed `vmux: read your orders` once and pressed Enter 2 "
            "time(s)" in failed.stdout
        )
        assert self.typed() == [NUDGE_LINE]
        assert self.enters() == 2

    def test_a_claude_seat_is_never_nudged_on_send(self) -> None:
        """A Claude seat is woken by its own hook: a send types nothing, idle or not."""
        self.register("A", SURFACE_A, parent="LEAD-X")
        done = self.cli("send", "A", "rebase")
        assert done.returncode == 0, done.stdout + done.stderr
        assert "terminal.paste" not in self.methods()
        assert "surface.input_state" not in self.methods()

    def test_ledger_hand_off_rides_the_journal(self) -> None:
        """A ledger hand-off tells the next seat on the journal; the export keeps it."""
        self.register("A", SURFACE_A, parent="LEAD-X")
        self.register("B", SURFACE_B, parent="LEAD-X")
        note = "builder=A checkers=B lander=- r"
        spec = self.cli("ledger", "u1", "spec", "-", "-", note)
        assert spec.returncode == 0, spec.stdout + spec.stderr
        assert "told: A" in spec.stdout
        bodies = [str(p["body"]) for p in self.sent()]
        assert any(
            body.startswith("LEDGER ") and "u1" in body for body in bodies
        ), bodies
        assert [p["target"] for p in self.sent()] == [SURFACE_A]
        mailbox = (self.team / "seats" / "A" / "MAILBOX.md").read_text()
        assert " from LEAD-X | LEDGER " in mailbox
        assert self.typed() == []

    def test_close_waits_for_an_unread_journal_message(self) -> None:
        """G3 on the journal: an unread team message to the seat stops its close."""
        self.register("A", SURFACE_A)
        _ = (self.team / "seats" / "A" / "HANDOFF.md").write_text("done\n")
        self.queue(SURFACE_A, "last order")
        refused = self.cli("close", "A")
        assert refused.returncode == 2, refused.stdout + refused.stderr
        assert "1 team message(s) to it not read yet" in refused.stderr
        assert "surface.close" not in self.methods()
        self.fake.messages[0]["state"] = "read"
        closed = self.cli("close", "A")
        assert closed.returncode == 0, closed.stdout + closed.stderr
        assert "CLOSED A" in closed.stdout

    def test_a_refused_journal_write_is_not_sent(self) -> None:
        """G6: a message the app did not store fails by name and exports nothing."""
        self.register("A", SURFACE_A, parent="LEAD-X")
        failed = self.cli("send", "B", "hello")
        assert failed.returncode == 1
        assert (
            "UNSUBMITTED B: B is not an open seat of this team; nothing sent"
            in failed.stdout
        )
        assert not (self.team / "seats" / "B" / "MAILBOX.md").exists()
        assert self.sent() == []

    def test_a_launched_helper_answers_its_lead_without_the_teams_root(self) -> None:
        """A helper's pane has VMUX_TEAM_FOLDER, not its opener's VMUX_TEAMS_DIR.

        Live check of unit 2: HELPER-1's `cmux team send LEAD` found no team, because
        the store folder was read as a named one. The folder's own root decides.
        """
        root = self.tmp / "scratch-teams"
        lead_id = "2A99CCAD-418A-40C2-8234-129C717C6F49"
        store = root / lead_id
        (store / "seats" / "HELPER-1").mkdir(parents=True)
        (root / "by-pane").mkdir()
        _ = (root / "by-pane" / lead_id).write_text(f"{lead_id}\t{store}\tLEAD\t-\n")
        lead = ["2026-12-06T23:36:17Z", "LEAD", "lead", WORKSPACE, SURFACE_LEAD, "-"]
        lead += [lead_id, "lead", "-", "-", "-", "-", "-", "-"]
        helper = ["2026-12-06T23:36:41Z", "HELPER-1", "open", WORKSPACE, SURFACE_A]
        helper += ["surface:7", "-", "-", "m", "1", "s-1", "LEAD", "claude", "-"]
        rows = "\t".join(lead) + "\n" + "\t".join(helper) + "\n"
        _ = (store / "seats.tsv").write_text(rows)
        built = self.helper_cli(store, "fsck")
        assert built.returncode == 0, built.stdout + built.stderr
        done = self.helper_cli(store, "send", "lead", "ORDER-1 received")
        assert done.returncode == 0, done.stdout + done.stderr
        assert "SENT LEAD: message m0001-00 queued (note)" in done.stdout
        # The lead row names no agent kind: no nudge is tried (live check, 00:10:29Z).
        assert "UNSUBMITTED" not in done.stdout, done.stdout
        assert "agent.message.list" not in self.methods()
        assert [(p["target"], p["from"]) for p in self.sent()] == [
            (SURFACE_LEAD, "HELPER-1")
        ]

    def helper_cli(self, store: Path, *words: str) -> subprocess.CompletedProcess[str]:
        """Run the CLI as a launched HELPER-1: its folder known, no teams root."""
        keep = ("PATH", "TMPDIR", "USER", "LANG")
        environment = {key: os.environ[key] for key in keep if key in os.environ}
        environment |= {
            "HOME": str(self.tmp / "home"),
            "TEAM_SEAT": "HELPER-1",
            "VMUX_TEAM_FOLDER": str(store),
            "CMUX_CLI_SENTRY_DISABLED": "1",
            "VMUX_CLAUDE_ACCOUNTS_DIR": str(self.tmp / "accounts"),
            "CMUX_CLAUDE_HOOK_STATE_PATH": str(self.tmp / "hooks.json"),
        }
        command = [os.environ["CMUX_CLI_BIN"], "--socket", str(self.tmp / "app.sock")]
        return subprocess.run(
            [*command, "team", *words],
            env=environment,
            capture_output=True,
            text=True,
            timeout=60,
            check=False,
        )


if __name__ == "__main__":
    _ = unittest.main()
