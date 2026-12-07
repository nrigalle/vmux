#!/usr/bin/env python3
"""Exercise Codex and agy seats in `cmux team` (team unit 8) on a private fake app.

Each test is a counter-example from integrate-3b or build-5 that the base fails:
`open --kind codex|agy` is confirmed by the kind's own hook record and transcript
(agy keeps no `-i` brief in its prompt history: F1), the nudge reaches an agy seat
and is proven by its hook record (F2), and the Codex and agy hooks hand the team
protocol and orders to the model in each agent's own hook form. The fake app writes
what the agent would on launch: its hook record and the brief in its transcript, in
the shapes agy 1.5.24 and Codex 0.171 write them. The CLI is CMUX_CLI_BIN; every
store sits in a temporary folder, so no live session, pane or the person's ~/.gemini
or ~/.codex is touched. Cost: one CLI process per step, under a second each; CPU
only (file and socket work).
"""

from __future__ import annotations

import os
import re
import json
import time
import shlex
import tempfile
import unittest
import threading
import subprocess
import socketserver

from pathlib import Path
from typing import cast, final, override

REFUSED = 2
NUDGE_LINE = "vmux: read your orders"
SURFACE_A = "C69CEE0E-6FD0-43B9-BB2D-95537A12DDFD"
WORKSPACE = "4BD629BA-E63C-42B7-B557-8F13BFF09192"
CHILD = "0C0C0C0C-3333-4333-8333-333333333333"
TEAM_TOML = """[team]
lead = "LEAD-X"
[watch]
open_floor_percent = 0
"""
# The hook store each kind's Vmux hooks write (`<suffix>-hook-sessions.json`).
STORES = {"codex": "codex", "agy": "antigravity"}

Row = dict[str, object]


def launch_prompt(command: str) -> tuple[str, str]:
    """Give the kind and the first prompt of a `surface.respawn` command.

    The command is `/bin/sh -c <launcher> vmux-team-open <inner>`; the inner text runs
    `/bin/sh -c <seat command>`, whose last word is the brief.
    """
    inner = shlex.split(shlex.split(command)[-1])[-1]
    kind = "agy" if "CMUX_AGY_WRAPPER_SHIM" in inner else "codex"
    return kind, shlex.split(inner)[-1]


def iso_now(*, milliseconds: bool) -> str:
    """Give the time now as agy (seconds) or Codex (milliseconds) writes it."""
    now = time.time()
    stamp = time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(now))
    return f"{stamp}.{int(now * 1000) % 1000:03d}Z" if milliseconds else stamp + "Z"


def transcript_line(kind: str, prompt: str) -> Row:
    """Give the line the agent writes for its first prompt (agy step, Codex message)."""
    if kind == "agy":
        content = f"<USER_REQUEST>\n{prompt}\n</USER_REQUEST>\n<ADDITIONAL_METADATA>"
        step: Row = {"step_index": 0, "type": "USER_INPUT", "content": content}
        return step | {"created_at": iso_now(milliseconds=False)}
    text = [{"type": "input_text", "text": prompt}]
    payload: Row = {"type": "message", "role": "user", "content": text}
    item: Row = {"type": "response_item", "payload": payload}
    return item | {"timestamp": iso_now(milliseconds=True)}


@final
class FakeAgentApp(socketserver.ThreadingUnixStreamServer):
    """A Unix socket that answers from a table and launches fake Codex and agy seats."""

    daemon_threads: bool = True

    def __init__(self, path: str, hooks: Path) -> None:
        """Bind the socket; seats it launches write their records under `hooks`."""
        super().__init__(path, FakeAgentHandler)
        self.hooks: Path = hooks
        self.answers: dict[str, object] = {}
        self.requests: list[tuple[str, Row]] = []

    def launch(self, params: Row) -> Row:
        """Start a fake seat: its hook record and its transcript holding the brief."""
        kind, prompt = launch_prompt(str(params["command"]))
        transcript = self.hooks / f"{kind}-transcript.jsonl"
        line = json.dumps(transcript_line(kind, prompt))
        _ = transcript.write_text(line + "\n", encoding="utf-8")
        self.record(kind, str(params["surface_id"]), transcript=str(transcript))
        return {}

    def record(self, kind: str, surface: str, **fields: object) -> None:
        """Write the one session record of `surface` in the kind's hook store."""
        now = time.time()
        record: Row = {"sessionId": f"s-{kind}", "workspaceId": WORKSPACE}
        record |= {"surfaceId": surface, "startedAt": now, "updatedAt": now}
        if "transcript" in fields:
            record["transcriptPath"] = fields.pop("transcript")
        record |= fields
        store = {"version": 1, "sessions": {f"s-{kind}": record}}
        path = self.hooks / f"{STORES[kind]}-hook-sessions.json"
        _ = path.write_text(json.dumps(store), encoding="utf-8")


class FakeAgentHandler(socketserver.StreamRequestHandler):
    """One CLI connection: a JSON request a line, a JSON reply a line."""

    @override
    def handle(self) -> None:
        """Reply to each line; a non-JSON line (a handshake) gets OK."""
        app = cast("FakeAgentApp", self.server)
        for raw in self.rfile:
            if not raw.startswith(b"{"):
                _ = self.wfile.write(b"OK\n")
                continue
            request = cast("Row", json.loads(raw))
            method = str(request["method"])
            params = cast("Row", request.get("params") or {})
            app.requests.append((method, params))
            if method == "events.stream":
                # No prompt event on the bus: only the agent's hook record can prove it.
                ack = {"type": "ack", "replay_count": 0, "resume": {"latest_seq": 0}}
                _ = self.wfile.write(json.dumps(ack).encode() + b"\n")
                return
            if method == "surface.respawn":
                result: object = app.launch(params)
            else:
                result = app.answers.get(method, {})
            reply: Row = {"id": request["id"], "ok": True, "result": result}
            _ = self.wfile.write(json.dumps(reply).encode() + b"\n")


@final
class TeamKindsTest(unittest.TestCase):
    """Codex and agy seats against the fake app and a temporary team folder."""

    def __init__(self, method: str = "runTest") -> None:
        """Declare the fixture; setUp fills it for each test."""
        super().__init__(method)
        self.tmp: Path = Path()
        self.team: Path = Path()
        self.app: FakeAgentApp | None = None
        self.thread: threading.Thread | None = None

    @override
    def setUp(self) -> None:
        """Make the team folder, the team file, the hook stores and the fake app."""
        self.tmp = Path(tempfile.mkdtemp(prefix="vkinds-", dir="/tmp"))
        self.team = self.tmp / "team"
        for folder in ("briefs", "state", "seats/A", "seats/O", "hooks", "home"):
            (self.tmp / ("" if folder in {"hooks", "home"} else "team") / folder).mkdir(
                parents=True, exist_ok=True
            )
        folder = f'[team]\nfolder = "{self.team}"\n'
        text = TEAM_TOML.replace("[team]\n", folder)
        _ = (self.tmp / "team.toml").write_text(text, encoding="utf-8")
        self.app = FakeAgentApp(str(self.tmp / "app.sock"), self.tmp / "hooks")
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
    def fake(self) -> FakeAgentApp:
        """The running fake app."""
        assert self.app is not None
        return self.app

    def run_cli(
        self, words: list[str], extra: dict[str, str], stdin: str = ""
    ) -> subprocess.CompletedProcess[str]:
        """Run the CLI on the fake socket with private stores and a private HOME."""
        keep = ("PATH", "TMPDIR", "USER", "LANG")
        environment = {key: os.environ[key] for key in keep if key in os.environ}
        environment |= {
            "HOME": str(self.tmp / "home"),
            "CMUX_CLI_SENTRY_DISABLED": "1",
            "CMUX_TEAM_NUDGE_WAIT_S": "2",
            "VMUX_TEAMS_DIR": str(self.tmp / "teams"),
            "CMUX_AGENT_HOOK_STATE_DIR": str(self.tmp / "hooks"),
            "VMUX_CLAUDE_ACCOUNTS_DIR": str(self.tmp / "accounts"),
            "CMUX_CLAUDE_HOOK_STATE_PATH": str(self.tmp / "hooks" / "claude.json"),
        } | extra
        command = [os.environ["CMUX_CLI_BIN"], "--socket", str(self.tmp / "app.sock")]
        return subprocess.run(
            [*command, *words],
            env=environment,
            input=stdin,
            capture_output=True,
            text=True,
            timeout=60,
            check=False,
        )

    def team_cli(self, *words: str, **extra: str) -> subprocess.CompletedProcess[str]:
        """Run `cmux team <verb> --config <team file> <words...>` as seat O."""
        config = ["--config", str(self.tmp / "team.toml")]
        environment = {"TEAM_SEAT": "O", "CMUX_WORKSPACE_ID": WORKSPACE} | extra
        return self.run_cli(["team", words[0], *config, *words[1:]], environment)

    def register(self, seat: str, surface: str, kind: str) -> None:
        """Write an open 14-column registry row for a seat of `kind` on a fake pane."""
        cells = ["2026-12-07T09:00:00Z", seat, "open", WORKSPACE, surface, "surface:7"]
        cells += ["-", "builder", "-", "-", "s-1", "O", kind, "-"]
        with (self.team / "state" / "seats.tsv").open("a", encoding="utf-8") as book:
            _ = book.write("\t".join(cells) + "\n")

    def calls(self, method: str) -> list[Row]:
        """List the params of every request of one method, in order."""
        return [params for name, params in self.fake.requests if name == method]

    def open_seat(self, kind: str) -> subprocess.CompletedProcess[str]:
        """Open seat GEM-1 of `kind` from seat O's pane, through the kind's shim."""
        shim = {"agy": "CMUX_AGY_WRAPPER_SHIM", "codex": "CMUX_CODEX_WRAPPER_SHIM"}
        _ = (self.team / "briefs" / "GEM-1.md").write_text("do it", encoding="utf-8")
        self.fake.answers["surface.split"] = {"surface_id": CHILD, "surface_ref": "s:9"}
        return self.team_cli("open", "GEM-1", "--kind", kind, **{shim[kind]: "/bin/sh"})

    def assert_opened(self, kind: str, done: subprocess.CompletedProcess[str]) -> str:
        """Check the seat opened as `kind` with no account; give its launch command."""
        assert done.returncode == 0, done.stdout + done.stderr
        assert f"OPENED GEM-1 on s:9 ({kind} default model, account -" in done.stdout
        row = (self.team / "state" / "seats.tsv").read_text().splitlines()[-1]
        assert row.split("\t")[12] == kind, row
        return str(self.calls("surface.respawn")[0]["command"])

    def test_open_codex_is_confirmed_by_its_rollout(self) -> None:
        """A Codex seat starts unsandboxed through its shim; its rollout confirms."""
        command = self.assert_opened("codex", self.open_seat("codex"))
        assert "CMUX_CODEX_WRAPPER_SHIM" in command
        assert "--dangerously-bypass-approvals-and-sandbox" in command
        assert "VMUX_CLAUDE_ACCOUNT" not in command

    def test_open_agy_is_confirmed_by_its_session_transcript(self) -> None:
        """An agy seat: no `-i` brief in agy's history (F1); its transcript confirms."""
        done = self.open_seat("agy")
        command = self.assert_opened("agy", done)
        assert "CMUX_AGY_WRAPPER_SHIM" in command
        history = self.tmp / "home" / ".gemini" / "antigravity-cli" / "history.jsonl"
        assert not history.exists()

    def test_open_refuses_an_unknown_kind_before_any_pane(self) -> None:
        """A kind that is no seat kind is refused by name, nothing opened."""
        done = self.team_cli("open", "GEM-1", "--kind", "grok")
        assert done.returncode == REFUSED, done.stdout + done.stderr
        assert "is not a seat kind: claude, codex or agy" in done.stderr
        assert not self.calls("surface.split")

    def test_nudge_reaches_an_agy_seat(self) -> None:
        """F2: an agy seat is nudged with the plain line; its hook record proves it."""
        self.register("A", SURFACE_A, "agy")
        message = {"id": "m-1", "recipient_surface_id": SURFACE_A, "state": "queued"}
        self.fake.answers["agent.message.list"] = {"messages": [message]}
        self.fake.answers["surface.input_state"] = {"state": "empty", "agent": True}
        # agy's PreInvocation hook writes its record when it takes the typed line.
        later = time.time() + 30
        self.fake.record(
            "agy", SURFACE_A, updatedAt=later, hookEventName="PreInvocation"
        )
        done = self.team_cli("deliver", "A")
        assert done.returncode == 0, done.stdout + done.stderr
        assert f"NUDGED A: typed `{NUDGE_LINE}` once" in done.stdout, done.stdout
        assert [row["text"] for row in self.calls("terminal.paste")] == [NUDGE_LINE]

    def hook(self, agent: str, verb: str, stdin: str = "{}") -> Row:
        """Run `cmux hooks <agent> <verb>` in seat A's pane; give its JSON answer."""
        environment = {"CMUX_SURFACE_ID": SURFACE_A, "TEAM_SEAT": "A"}
        environment["VMUX_TEAM_FOLDER"] = str(self.team)
        done = self.run_cli(["hooks", agent, verb], environment, stdin=stdin)
        assert done.returncode == 0, done.stdout + done.stderr
        return cast("Row", json.loads(done.stdout.strip().splitlines()[-1]))

    def test_agy_hooks_hand_the_protocol_and_orders_to_its_model(self) -> None:
        """agy: protocol at SessionStart, orders before a model call and at Stop."""
        steps = self.hook("antigravity", "team-context")["injectSteps"]
        text = cast("list[dict[str, dict[str, str]]]", steps)[0]["systemMessage"]
        assert text["systemMessage"].startswith("VMUX TEAM: you are helper A.")
        self.fake.answers["agent.message.claim"] = {"text": "ORDER-1 rebase now"}
        drained = self.hook("antigravity", "inbox-drain")["injectSteps"]
        assert "ORDER-1 rebase now" in json.dumps(drained)
        stop = self.hook("antigravity", "inbox-stop")
        assert stop == {"decision": "continue", "reason": "ORDER-1 rebase now"}
        claims = self.calls("agent.message.claim")
        assert [row["via"] for row in claims] == ["agy.prompt-submit", "agy.stop"]
        self.fake.answers["agent.message.claim"] = {"text": ""}
        assert self.hook("antigravity", "inbox-stop") == {}

    def test_codex_session_start_gets_the_team_protocol(self) -> None:
        """Codex: the SessionStart companion gives the protocol as its context."""
        answer = self.hook("codex", "team-context")
        output = cast("dict[str, str]", answer["hookSpecificOutput"])
        assert output["hookEventName"] == "SessionStart"
        assert output["additionalContext"].startswith("VMUX TEAM: you are helper A.")

    def wait_and_ls_trust_the_hooks(self, kind: str) -> None:
        """Check a `kind` seat whose Stop hook ended its turn is done for wait and ls.

        The app's status still says `working` (live run 3, 7 Dec 2026: five minutes
        after a Codex seat's Stop hook), so the base checks in instead of telling.
        """
        self.register("A", SURFACE_A, kind)
        lagging = {"surface_id": SURFACE_A, "state": "working", "source": "osc"}
        self.fake.answers["system.agent_status"] = {"surfaces": [lagging]}
        transcript = self.tmp / "hooks" / "transcript.jsonl"
        _ = transcript.write_text("{}\n", encoding="utf-8")
        with subprocess.Popen(["/bin/sleep", "60"]) as agent:
            ended: Row = {"agentLifecycle": "idle", "hookEventName": "Stop"}
            ended["pid"] = agent.pid
            self.fake.record(kind, SURFACE_A, transcript=str(transcript), **ended)
            waited = self.team_cli("wait", "--children", "all", "--timeout", "3")
            listed = self.team_cli("ls", "--json")
            agent.kill()
        assert waited.returncode == 0, waited.stdout + waited.stderr
        assert waited.stdout.strip() == "NEWS A done", waited.stdout
        row = cast("list[Row]", json.loads(listed.stdout))[0]
        assert (row["state"], row["classifiedBy"]) == ("free", "hook"), row

    def test_wait_and_ls_trust_a_codex_seats_hooks(self) -> None:
        """Seat states per kind: Codex."""
        self.wait_and_ls_trust_the_hooks("codex")

    def test_wait_and_ls_trust_an_agy_seats_hooks(self) -> None:
        """Seat states per kind: agy."""
        self.wait_and_ls_trust_the_hooks("agy")

    def test_codex_hook_scripts_stay_in_the_callers_home(self) -> None:
        """Codex hook scripts go under the caller's $HOME, never the account's home.

        Foundation's home folder ignores HOME on macOS, so a caller with its own
        HOME and no hook state folder (a test, a seat with a scratch home) wrote
        the person's ~/.cmux/hooks: this unit's team-context script appeared there
        on 7 Dec 2026 at 15:10:35, from a wrapper test run.
        """
        home = self.tmp / "home"
        environment = {"HOME": str(home), "CODEX_HOME": str(home / "codex")}
        environment |= {"PATH": "/usr/bin:/bin", "CMUX_CLI_SENTRY_DISABLED": "1"}
        done = subprocess.run(
            [os.environ["CMUX_CLI_BIN"], "hooks", "codex", "inject-args"],
            env=environment,
            capture_output=True,
            text=True,
            timeout=60,
            check=False,
        )
        assert done.returncode == 0, done.stderr
        found = cast("list[str]", re.findall(r"command='''(.*?)'''", done.stdout))
        scripts = [Path(path) for path in found]
        assert scripts, done.stdout
        mine = home.resolve()
        outside = [
            str(path) for path in scripts if not path.resolve().is_relative_to(mine)
        ]
        assert not outside, f"hook scripts outside the caller's HOME: {outside}"
        assert all(path.is_file() for path in scripts), scripts


if __name__ == "__main__":
    _ = unittest.main()
