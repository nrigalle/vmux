#!/usr/bin/env python3
"""Check the Vmux Claude account switch through the real wrapper and the real CLI.

Every Claude here is a stub that records its argv and environment; probes answer with
the server lines captured on 12 Nov 2026, so nothing reaches Anthropic.

- pick (step 1): a launch with no login chosen gets the account the pool picks; one
  that already chose keeps it; the switch off or an older CLI changes nothing.
- move (step 4): after a real usage limit the mover marks the slot out and respawns the
  pane through a fake app socket; that command, run through the wrapper, starts the
  same session on the new slot with its flags and one message. A burst 429 moves
  nothing (amendment A).

Run: CMUX_ACCOUNT_SWITCH_CLI=<built cmux CLI> python3 <this file>.
CMUX_ACCOUNT_SWITCH_WRAPPER checks another wrapper copy (the negative control).
"""

from __future__ import annotations

import os
import sys
import json
import time
import shutil
import socket
import tempfile
import threading
import subprocess

from pathlib import Path
from datetime import UTC, datetime
from dataclasses import field, dataclass

from node_runtime import ensure_node_on_path

ROOT = Path(__file__).resolve().parents[1]
SESSION = "6fdd5a56-9455-4376-888b-f5e09774c0dc"
RECORD = "b3af5b55-95a3-47c0-be52-b2931e47634c"
SLOT_VAR = "CLAUDE_SECURESTORAGE_CONFIG_DIR"
CHOSEN_VAR = "VMUX_CLAUDE_ACCOUNT"
WRAPPER_DIR = "cmux.app/Contents/Resources/bin"
SLOT1_RESET = 1794711600
APP_PATH = "/usr/bin:/bin:/usr/sbin:/sbin"
MESSAGE = (
    "Your Claude account hit its usage limit; you are on another one now. "
    "Background shells and monitors started before the move are gone: "
    "restart the ones you still need, then continue where you stopped."
)
WORKSPACE = "2784FCB3-5523-44D8-B105-7A122ED422B0"
TEAM_LEAD = "AB165197-0000-4000-8000-000000000001"
HOOK_SETTINGS = '{"preferredNotifChannel":"notifications_disabled","hooks":{}}'


def probe_line(status: str, reset: int, used: float) -> str:
    """Build one captured `rate_limit_event` line (12 Nov 2026 shapes)."""
    window = {"utilization": used, "resetsAt": reset, "status": status}
    info = {
        "status": status,
        "resetsAt": reset,
        "rateLimitType": "seven_day",
        "unifiedWindows": {"seven_day": window},
    }
    return json.dumps({"type": "rate_limit_event", "rate_limit_info": info})


# Captured answers per login: default 59 %, slots 1 and 2 out, slot 3 empty.
PROBES = {
    "default": probe_line("allowed", 1794949200, 0.59),
    "1": probe_line("rejected", SLOT1_RESET, 1),
    "2": probe_line("rejected", 1794502800, 1),
    "3": probe_line("allowed", 1795089600, 0),
}


def limit_record(record: str, quota: dict[str, object] | None) -> str:
    """Build a transcript API error record, with or without a quota block.

    Stamped now: the mover ignores records older than 15 minutes.
    """
    stamp = datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%S.000Z")
    line: dict[str, object] = {
        "uuid": record,
        "timestamp": stamp,
        "type": "assistant",
        "isSidechain": False,
        "isApiErrorMessage": True,
        "error": "rate_limit",
    }
    if quota is not None:
        line["quotaLimits"] = quota
    return json.dumps(line)


def real_limit() -> str:
    """Return slot 1's real weekly limit record, stamped at the call.

    Called after the stand-in for the failed Claude started, as in real use: the mover
    ignores a record written before the process that runs the session (6 Dec 2026).
    """
    quota: dict[str, object] = {
        "status": "rejected",
        "resetsAt": SLOT1_RESET,
        "rateLimitType": "seven_day",
    }
    return limit_record(RECORD, quota)


BURST_429 = limit_record("aaaaaaaa-0000-4000-8000-000000000429", None)
LAUNCH_FLAGS = ["--model", "claude-opus-5-5", "--permission-mode", "bypassPermissions"]

FAKE_CLAUDE = """#!/usr/bin/env bash
# Stub Claude: a probe prints its login's captured line; a session records itself.
# The probe runs with a clean environment (HOME kept), so its data lives under HOME.
if [[ " $* " == *" --safe-mode "* ]]; then
  slot="${CLAUDE_SECURESTORAGE_CONFIG_DIR##*/}"
  [[ -n "${CLAUDE_SECURESTORAGE_CONFIG_DIR:-}" ]] || slot=default
  printf 'probe %s\\n' "$slot" >> "$HOME/probes.log"
  cat "$HOME/probe-$slot.jsonl"
  exit 0
fi
printf '%s\\n' "$@" > "$FAKE_CLAUDE_ARGS_LOG"
env > "$FAKE_CLAUDE_ENV_LOG"
pwd > "$FAKE_CLAUDE_CWD_LOG"
"""

FAKE_CMUX = """#!/usr/bin/env bash
# Stub bundled CLI: hook settings, and `claude-account` handed to the real CLI.
if [[ "$1" == "hooks" && "$2" == "claude" && "$3" == "inject-settings" ]]; then
  printf '%s' "$FAKE_HOOK_SETTINGS"
  exit 0
fi
if [[ "${1:-}" == "claude-account" ]]; then
  if [[ -n "${FAKE_OLD_CLI:-}" ]]; then printf 'Usage: cmux <command>\\n'; exit 1; fi
  exec "$REAL_CMUX_CLI" "$@"
fi
if [[ "${1:-}" == "team" ]]; then
  exec "$REAL_CMUX_CLI" "$@"
fi
exit 0
"""


@dataclass
class Harness:
    """Paths of one throwaway home: stubs, the accounts root and the logs."""

    tmp: Path
    accounts: Path

    @property
    def env_log(self) -> Path:
        """Return the file holding the stub session's environment."""
        return self.tmp / "claude-env.log"

    @property
    def args_log(self) -> Path:
        """Return the file holding the stub session's arguments, one per line."""
        return self.tmp / "claude-args.log"

    @property
    def wrapper(self) -> Path:
        """Return the wrapper copy under test."""
        return self.tmp / WRAPPER_DIR / "cmux-claude-wrapper"


@dataclass
class FakeAppSocket:
    """A Unix socket that answers every request with ok and records each line."""

    path: Path
    server: socket.socket | None = None
    lines: list[str] = field(default_factory=list)

    def start(self) -> None:
        """Bind, listen and serve connections on a daemon thread."""
        self.server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.server.bind(str(self.path))
        self.server.listen(8)
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self) -> None:
        """Accept connections until the socket closes."""
        while self.server is not None:
            try:
                connection, _ = self.server.accept()
            except OSError:
                return
            worker = threading.Thread(target=self.answer, args=(connection,))
            worker.daemon = True
            worker.start()

    def answer(self, connection: socket.socket) -> None:
        """Reply to each request line: JSON gets ok, a v1 line gets OK."""
        buffer = b""
        with connection:
            while chunk := connection.recv(65536):
                buffer += chunk
                while b"\n" in buffer:
                    raw, buffer = buffer.split(b"\n", 1)
                    connection.sendall(self.reply(raw.decode()))

    def reply(self, line: str) -> bytes:
        """Record a request line and return its answer."""
        self.lines.append(line)
        try:
            request_id = json.loads(line).get("id")
        except json.JSONDecodeError:
            return b"OK\n"
        return json.dumps({"id": request_id, "ok": True, "result": {}}).encode() + b"\n"

    def stop(self) -> None:
        """Close the listening socket."""
        if self.server is not None:
            self.server.close()
            self.server = None

    def requests(self, method: str) -> list[dict[str, object]]:
        """Return the decoded v2 requests of one method."""
        found: list[dict[str, object]] = []
        for line in self.lines:
            try:
                request = json.loads(line)
            except json.JSONDecodeError:
                continue
            if request.get("method") == method:
                found.append(request)
        return found


class Checks:
    """Collect failed expectations instead of stopping at the first."""

    def __init__(self) -> None:
        self.failures: list[str] = []

    def expect(self, condition: object, what: str) -> None:
        """Record `what` when `condition` is false."""
        if not condition:
            self.failures.append(what)


def make_executable(path: Path, content: str) -> None:
    """Write a script and make it runnable."""
    path.write_text(content, encoding="utf-8")
    path.chmod(0o755)


def read_text(path: Path) -> str:
    """Return a file's text, empty when it does not exist."""
    return path.read_text(encoding="utf-8") if path.exists() else ""


def read_env(path: Path) -> dict[str, str]:
    """Parse an `env` dump; empty when the stub never ran."""
    pairs = (line.partition("=") for line in read_text(path).splitlines())
    return {key: value for key, sep, value in pairs if sep}


def build_harness(
    tmp: Path, *, include_default: bool = True, enabled: bool = True
) -> Harness:
    """Create stubs, a wrapper copy and an accounts root with slots 1 to 3."""
    accounts = tmp / "accounts"
    for slot in ("1", "2", "3"):
        (accounts / slot).mkdir(parents=True)
    settings = {"enabled": enabled, "includeDefaultLogin": include_default}
    (accounts / "settings.json").write_text(json.dumps(settings), encoding="utf-8")
    for name in ("bin", "real-bin", "home", "tmp", "proj", WRAPPER_DIR):
        (tmp / name).mkdir(parents=True, exist_ok=True)
    for slot, line in PROBES.items():
        (tmp / f"home/probe-{slot}.jsonl").write_text(line + "\n", encoding="utf-8")
    harness = Harness(tmp=tmp, accounts=accounts)
    default_wrapper = ROOT / "Resources/bin/cmux-claude-wrapper"
    source = Path(os.environ.get("CMUX_ACCOUNT_SWITCH_WRAPPER", default_wrapper))
    shutil.copy2(source, harness.wrapper)
    harness.wrapper.chmod(0o755)
    make_executable(tmp / WRAPPER_DIR / "cmux", "#!/usr/bin/env bash\nexit 0\n")
    make_executable(tmp / "real-bin/claude", FAKE_CLAUDE)
    make_executable(tmp / "bin/cmux", FAKE_CMUX)
    return harness


def base_env(harness: Harness, socket_path: Path) -> dict[str, str]:
    """Return a Vmux pane's environment, pointed at the stubs and the accounts."""
    node_dir = Path(ensure_node_on_path() or "/usr/bin/node").parent
    tmp = harness.tmp
    return {
        "PATH": f"{tmp / WRAPPER_DIR}:{tmp / 'real-bin'}:{node_dir}:/usr/bin:/bin",
        "HOME": str(tmp / "home"),
        "TMPDIR": str(tmp / "tmp"),
        "CMUX_SURFACE_ID": "11111111-2222-4333-8444-555555555555",
        "CMUX_SOCKET_PATH": str(socket_path),
        "CMUX_BUNDLED_CLI_PATH": str(tmp / "bin/cmux"),
        "CMUX_CLAUDE_HOOK_STATE_PATH": str(tmp / "hook-sessions.json"),
        "REAL_CMUX_CLI": os.environ["CMUX_ACCOUNT_SWITCH_CLI"],
        "VMUX_CLAUDE_ACCOUNTS_DIR": str(harness.accounts),
        "FAKE_HOOK_SETTINGS": HOOK_SETTINGS,
        "FAKE_CLAUDE_ARGS_LOG": str(harness.args_log),
        "FAKE_CLAUDE_ENV_LOG": str(harness.env_log),
        "FAKE_CLAUDE_CWD_LOG": str(tmp / "claude-cwd.log"),
    }


def run(argv: list[str], env: dict[str, str], cwd: Path) -> None:
    """Run one command with a fixed environment, ignoring its exit status."""
    subprocess.run(
        argv, cwd=cwd, env=env, capture_output=True, text=True, check=False, timeout=120
    )


def run_wrapper(harness: Harness, env: dict[str, str], argv: list[str]) -> None:
    """Run the wrapper copy like a `claude` typed in a pane."""
    run([str(harness.wrapper), *argv], env, harness.tmp / "proj")


def log_lines(harness: Harness) -> list[str]:
    """Return the switch.log lines of the accounts root."""
    return read_text(harness.accounts / "switch.log").splitlines()


def probes(harness: Harness) -> list[str]:
    """Return the logins the stub probe was called for, in order."""
    return read_text(harness.tmp / "home/probes.log").split()[1::2]


def chosen(env: dict[str, str]) -> tuple[str | None, str | None]:
    """Return the chosen marker and the slot variable of an environment."""
    return env.get(CHOSEN_VAR), env.get(SLOT_VAR)


def wait_for_probes(harness: Harness, count: int) -> None:
    """Wait (at most 20 s) until the detached refresh made `count` probes."""
    deadline = time.monotonic() + 20
    while len(probes(harness)) < count and time.monotonic() < deadline:
        time.sleep(0.1)
    # The refresh stores its results right after its last probe returns.
    time.sleep(0.5)


def check_first_pick(checks: Checks, harness: Harness, began: float) -> None:
    """Check the first launch: no probe in the launch, recorded, refresh after."""
    took = time.monotonic() - began
    checks.expect(took < 3, f"pick: launch waited {took:.1f} s (probes in the launch)")
    args = read_text(harness.args_log).splitlines()
    session = args[args.index("--session-id") + 1] if "--session-id" in args else "?"
    seen = chosen(read_env(harness.env_log))
    # No reading yet: pool order, the default login.
    checks.expect(seen == ("default", None), f"pick: default login, got {seen}")
    state = json.loads(read_text(harness.accounts / "state.json") or "{}")
    placed = state.get("placements", {}).get(session)
    checks.expect(placed == "default", f"pick: session recorded, got {placed}")
    wanted = f"launch-pick session={session} slot=default"
    checks.expect(any(wanted in line for line in log_lines(harness)), "pick: log")
    wait_for_probes(harness, len(PROBES))
    found = sorted(probes(harness))
    checks.expect(found == ["1", "2", "3", "default"], f"pick: refresh {found}")


def scenario_pick(checks: Checks) -> None:
    """Check picks, cached readings, amendment C, a kept slot and an older CLI."""
    with tempfile.TemporaryDirectory(prefix="vmux-acct-pick-") as directory:
        harness = build_harness(Path(directory))
        app = FakeAppSocket(path=harness.tmp / "app.sock")
        app.start()
        env = base_env(harness, app.path)
        began = time.monotonic()
        run_wrapper(harness, env, ["--model", "opus"])
        check_first_pick(checks, harness, began)
        # Four more launches inside 10 minutes use the readings, never probe again, and all
        # fill the default login, which resets before slot 3 and still has 41 % (the owner's
        # rule, 6 Dec 2026; amendment C's spread sent the fourth to slot 3).
        targets = []
        for _ in range(4):
            run_wrapper(harness, env, [])
            targets.append(chosen(read_env(harness.env_log))[0])
        checks.expect(len(probes(harness)) == len(PROBES), "pick: readings reused")
        wanted = ["default", "default", "default", "default"]
        checks.expect(targets == wanted, f"pick: C order {targets}, want {wanted}")
        # A launch that already chose a usable slot keeps it.
        run_wrapper(harness, {**env, SLOT_VAR: str(harness.accounts / "3")}, [])
        kept = read_env(harness.env_log).get(SLOT_VAR)
        checks.expect(kept == str(harness.accounts / "3"), "keep: usable slot kept")
        keep_logged = any("launch-keep" in line for line in log_lines(harness))
        checks.expect(keep_logged, "keep: log line")
        # A restore preset on slot 2, which is out, is moved before its first turn.
        run_wrapper(harness, {**env, SLOT_VAR: str(harness.accounts / "2")}, [])
        moved = read_env(harness.env_log).get(SLOT_VAR)
        checks.expect(moved != str(harness.accounts / "2"), "repick: out slot left")
        # An older CLI that does not know the verb prints help: nothing changes.
        run_wrapper(harness, {**env, "FAKE_OLD_CLI": "1"}, [])
        old = chosen(read_env(harness.env_log))
        checks.expect(old == (None, None), f"old CLI: env unchanged, got {old}")
        app.stop()


def scenario_off(checks: Checks) -> None:
    """Check amendment D: with the switch off a launch is untouched and unprobed."""
    with tempfile.TemporaryDirectory(prefix="vmux-acct-off-") as directory:
        harness = build_harness(Path(directory), enabled=False)
        app = FakeAppSocket(path=harness.tmp / "app.sock")
        app.start()
        run_wrapper(harness, base_env(harness, app.path), [])
        off = chosen(read_env(harness.env_log))
        checks.expect(off == (None, None), f"off: env unchanged, got {off}")
        checks.expect(not probes(harness), "off: no probe")
        app.stop()


def write_team(teams: Path, workspace: str) -> None:
    """Write one started team file, led by TEAM_LEAD, in `workspace`."""
    teams.mkdir(parents=True, exist_ok=True)
    team = {
        "name": "Scratch team (A)",
        "leadStableSurfaceID": TEAM_LEAD,
        "leadSurfaceID": "11FD72A4-0000-4000-8000-000000000001",
        "workspaceID": workspace,
        "planPath": str(teams / "plan.md"),
        "startedAt": time.time(),
    }
    (teams / f"{TEAM_LEAD}.json").write_text(json.dumps(team), encoding="utf-8")


def scenario_install_a(checks: Checks) -> None:
    """Check items 6 and 10 of install A through the wrapper and the CLI.

    A launch in a started team's workspace carries the team's brain label (existing
    labels kept); any other launch carries none. `claude --resume <flag>` (the session
    picker) never gives the flag to the switch as a session id.
    """
    with tempfile.TemporaryDirectory(prefix="vmux-install-a-") as directory:
        harness = build_harness(Path(directory))
        app = FakeAppSocket(path=harness.tmp / "app.sock")
        app.start()
        teams = harness.tmp / "teams"
        env = {**base_env(harness, app.path), "VMUX_TEAMS_DIR": str(teams)}
        env["CMUX_WORKSPACE_ID"] = WORKSPACE
        run_wrapper(harness, env, [])
        none = read_env(harness.env_log).get("BRAIN_SESSION_LABELS")
        checks.expect(none is None, f"label: none without a team, got {none}")
        write_team(teams, WORKSPACE)
        run_wrapper(harness, env, [])
        label = read_env(harness.env_log).get("BRAIN_SESSION_LABELS")
        checks.expect(label == "Scratch team A", f"label: team name, got {label}")
        run_wrapper(harness, {**env, "BRAIN_SESSION_LABELS": "cmux"}, [])
        merged = read_env(harness.env_log).get("BRAIN_SESSION_LABELS")
        checks.expect(merged == "cmux,Scratch team A", f"label: merged, got {merged}")
        other = {**env, "CMUX_WORKSPACE_ID": "072962F2-152C-48A7-92D2-DF9EAA181C57"}
        run_wrapper(harness, other, [])
        outside = read_env(harness.env_log).get("BRAIN_SESSION_LABELS")
        checks.expect(outside is None, f"label: other workspace, got {outside}")
        run_wrapper(harness, env, ["--resume", "--dangerously-skip-permissions"])
        flag = [line for line in log_lines(harness) if "session=--" in line]
        checks.expect(not flag, f"resume picker: a flag read as a session: {flag}")
        app.stop()


def write_session_record(
    harness: Harness, claude_pid: int | None, model: str = "claude-opus-5-5"
) -> None:
    """Write the hook store record the mover reads: launch argv, folder, process.

    The launch capture holds the slot the session really ran on (slot 1), as the
    wrapper's export puts it there; `pid` is the process its hooks ran in; `model`
    is the launch's `--model`. The record is stamped now: the hook store drops a
    record not updated for 7 days (CLI/cmux.swift pruneExpired), so the fixed
    12 Nov stamp made every move scenario fail from 19 Nov ("pane no longer runs
    the session"), on every CLI.
    """
    claude = str(harness.tmp / "real-bin/claude")
    flags = [LAUNCH_FLAGS[0], model, *LAUNCH_FLAGS[2:]]
    launch = {
        "arguments": [claude, *flags, "--append-system-prompt", "You are W-1."],
        "executablePath": claude,
        "workingDirectory": str(harness.tmp / "proj"),
        "environment": {SLOT_VAR: str(harness.accounts / "1")},
        "capturedAt": time.time() - 600,
    }
    record: dict[str, object] = {
        "sessionId": SESSION,
        "workspaceId": "W",
        "surfaceId": "P",
        "cwd": str(harness.tmp / "proj"),
        "startedAt": time.time() - 600,
        "updatedAt": time.time(),
        "launchCommand": launch,
    }
    if claude_pid is not None:
        record["pid"] = claude_pid
    store = {"version": 1, "sessions": {SESSION: record}}
    path = harness.tmp / "hook-sessions.json"
    path.write_text(json.dumps(store), encoding="utf-8")


def app_env(harness: Harness, env: dict[str, str]) -> dict[str, str]:
    """Return the app's own minimal environment (what a running Vmux has).

    Its PATH is the system one only (read from the running Vmux on 12 Nov): no
    `~/.local/bin`, no Homebrew, no stub folder. The person's PATH comes only from
    their login shell profile, written under HOME here.
    """
    profile = f"export PATH={harness.tmp / 'real-bin'}:$PATH\n"
    (harness.tmp / "home/.bash_profile").write_text(profile, encoding="utf-8")
    keep = ("HOME", "TMPDIR", "CMUX_SOCKET_PATH", "CMUX_BUNDLED_CLI_PATH")
    base = {key: env[key] for key in keep}
    base.update({"PATH": APP_PATH, "SHELL": "/bin/bash", "USER": "vmux-test"})
    return base


def run_mover(
    harness: Harness,
    env: dict[str, str],
    transcript: str,
    claude_pid: int,
    *,
    hook_path: bool = True,
) -> None:
    """Run `cmux claude-account move` the way the app's hook delivery starts it.

    The environment is the app's minimal one plus the hook event's captured
    variables (slot, Claude's pid and executable, the member flag, routing).
    With `hook_path` False it is run like live run 1 (by hand or by the
    watcher): no slot variable, and `CMUX_CLAUDE_PID` is the caller's Claude.
    """
    path = harness.tmp / "transcript.jsonl"
    path.write_text(transcript + "\n", encoding="utf-8")
    event = {
        SLOT_VAR: str(harness.accounts / "1"),
        "CMUX_CLAUDE_PID": str(claude_pid),
        "CMUX_AGENT_LAUNCH_EXECUTABLE": str(harness.tmp / "real-bin/claude"),
        "CMUX_COMPUTER_USE_MCP_DISABLED": "1",
        "CMUX_SURFACE_ID": "P",
        "CMUX_WORKSPACE_ID": "W",
        "CMUX_CLAUDE_HOOK_STATE_PATH": env["CMUX_CLAUDE_HOOK_STATE_PATH"],
        "VMUX_CLAUDE_ACCOUNTS_DIR": env["VMUX_CLAUDE_ACCOUNTS_DIR"],
    }
    words = ["--session", SESSION, "--transcript", str(path)]
    words += ["--workspace", "W", "--surface", "P"]
    if not hook_path:
        del event[SLOT_VAR]
    cli = env["REAL_CMUX_CLI"]
    mover_env = {**app_env(harness, env), **event}
    run([cli, "claude-account", "move", *words], mover_env, harness.tmp)


def respawn_command(checks: Checks, app: FakeAppSocket, harness: Harness) -> str:
    """Check the single respawn request and the state; return its command."""
    respawns = app.requests("surface.respawn")
    checks.expect(len(respawns) == 1, f"move: one respawn, got {len(respawns)}")
    params = respawns[0].get("params") if respawns else None
    params = params if isinstance(params, dict) else {}
    target = (params.get("surface_id"), params.get("focus"))
    checks.expect(target == ("P", False), f"move: pane P, no focus, got {target}")
    kinds = [line.split(" ")[1] for line in log_lines(harness)]
    in_order = "mark-out" in kinds and "move" in kinds
    in_order = in_order and kinds.index("mark-out") < kinds.index("move")
    checks.expect(in_order, f"move: mark-out before move, log {kinds}")
    state = json.loads(read_text(harness.accounts / "state.json") or "{}")
    slot1 = state.get("slots", {}).get("1", {}).get("outUntil")
    # The captured reset (15 Nov 2026, 03:00 UTC) is past after that date; the engine
    # then keeps the account out for its shortest out time, 10 minutes from the mark.
    wanted = max(SLOT1_RESET, time.time() + 600)
    near = slot1 is not None and abs(float(slot1) - wanted) < 120
    checks.expect(near, f"move: slot 1 out until its reset or 10 min, {slot1}")
    done = state.get("decisions", {}).get(RECORD, {}).get("done")
    checks.expect(done is True, "move: decision done")
    return str(params.get("command", ""))


def check_respawned_session(checks: Checks, harness: Harness) -> None:
    """Check the respawned Claude: same session, flags, message, slot, PATH, folder."""
    args = read_text(harness.args_log).splitlines()
    seen = read_env(harness.env_log)
    resumed = "--resume" in args and args[args.index("--resume") + 1] == SESSION
    checks.expect(resumed, f"respawn: resume of the same id, argv {args}")
    checks.expect("--session-id" not in args, "respawn: no new session id")
    for word in [*LAUNCH_FLAGS, "You are W-1.", MESSAGE]:
        checks.expect(word in args, f"respawn: kept {word!r}")
    wanted = ("3", str(harness.accounts / "3"))
    checks.expect(chosen(seen) == wanted, f"respawn: slot 3, got {chosen(seen)}")
    # The app's bin first, then the person's own PATH from their login shell profile.
    path = seen.get("PATH", "")
    app_first = path.startswith(f"{harness.tmp / 'bin'}:")
    checks.expect(app_first, f"respawn: app bin first on PATH, got {path}")
    person = str(harness.tmp / "real-bin") in path.split(":")
    checks.expect(person, "respawn: the person's PATH (profile) reached Claude")
    member = seen.get("CMUX_COMPUTER_USE_MCP_DISABLED") == "1"
    checks.expect(member, "respawn: member variable carried")
    cwd = read_text(harness.tmp / "claude-cwd.log").strip()
    same = bool(cwd) and Path(cwd).resolve() == (harness.tmp / "proj").resolve()
    checks.expect(same, f"respawn: in the session's folder, got {cwd}")


def scenario_move(checks: Checks) -> None:
    """Check step 4: a burst 429 moves nothing; a real limit moves to slot 3."""
    with tempfile.TemporaryDirectory(prefix="vmux-acct-move-") as directory:
        harness = build_harness(Path(directory), include_default=False)
        app = FakeAppSocket(path=harness.tmp / "app.sock")
        app.start()
        env = base_env(harness, app.path)
        # A live process standing for the failed Claude (the identity check needs it).
        claude = subprocess.Popen(["/bin/sleep", "60"])
        write_session_record(harness, claude.pid)
        run_mover(harness, env, BURST_429, claude.pid)
        checks.expect(not app.requests("surface.respawn"), "burst 429: no respawn")
        ignored = any(" ignored " in line for line in log_lines(harness))
        checks.expect(ignored, "burst 429: logged as ignored")
        run_mover(harness, env, real_limit(), claude.pid)
        claude.kill()
        command = respawn_command(checks, app, harness)
        pane_env = respawned_pane_env(harness, env)
        run(["/bin/sh", "-c", command], pane_env, harness.tmp)
        check_respawned_session(checks, harness)
        check_restore_keeps_slot(checks, harness, pane_env)
        app.stop()


def respawned_pane_env(harness: Harness, env: dict[str, str]) -> dict[str, str]:
    """Return the environment a respawned pane runs its command in.

    The app's minimal PATH; the person's login shell in the command gives the real one.
    """
    pane_env = {
        **app_env(harness, env),
        "CMUX_SURFACE_ID": env["CMUX_SURFACE_ID"],
        "CMUX_CLAUDE_HOOK_STATE_PATH": env["CMUX_CLAUDE_HOOK_STATE_PATH"],
        "VMUX_CLAUDE_ACCOUNTS_DIR": env["VMUX_CLAUDE_ACCOUNTS_DIR"],
        "CMUX_CLAUDE_WRAPPER_SHIM": str(harness.wrapper),
    }
    for name in ("FAKE_CLAUDE_ARGS_LOG", "FAKE_CLAUDE_ENV_LOG", "FAKE_CLAUDE_CWD_LOG"):
        pane_env[name] = env[name]
    pane_env["FAKE_HOOK_SETTINGS"] = HOOK_SETTINGS
    pane_env["REAL_CMUX_CLI"] = env["REAL_CMUX_CLI"]
    return pane_env


FABLE = "claude-fable-5-2"
OPUS = "claude-opus-5-5"
FABLE_RECORD = "35ac8ce9-0647-49e8-b3d9-d383f8dd67b1"


def fable_limit_transcript() -> str:
    """Return a Fable reply then the live Fable-only limit record, both stamped now.

    The record is the 12 Nov live one (model_requires_usage_credits, quota block
    null, limit type seven_day_overage_included): only Fable is out on that login.
    """
    now = datetime.now(UTC)
    stamp = now.strftime("%Y-%m-%dT%H:%M:%S.000Z")
    reply = {
        "uuid": "f-reply",
        "timestamp": stamp,
        "type": "assistant",
        "isSidechain": False,
        "message": {"model": FABLE},
    }
    info = {
        "status": "rejected",
        "resetsAt": int(now.timestamp()) + 5 * 86400,
        "rateLimitType": "seven_day_overage_included",
        "overageStatus": "rejected",
        "isUsingOverage": False,
    }
    limit = {
        "uuid": FABLE_RECORD,
        "timestamp": stamp,
        "type": "assistant",
        "isSidechain": False,
        "isApiErrorMessage": True,
        "error": "rate_limit",
        "apiError": "model_requires_usage_credits",
        "quotaLimits": None,
        "apiErrorParams": {"rate_limit_info": info},
        "message": {"model": "<synthetic>"},
    }
    return json.dumps(reply) + "\n" + json.dumps(limit)


def write_fable_state(accounts: Path, fable_out: set[str]) -> None:
    """Write fresh readings for slots 1-3 (30 % used) with Fable out on `fable_out`.

    Resets: slot 3 in 5 h, slot 1 (the failing session's) in 10 h, slot 2 in 50 h.
    Probed now, so the mover reads no stale account and starts no probe.
    """
    now = time.time()
    slots: dict[str, object] = {}
    for name, hours in (("1", 10), ("2", 50), ("3", 5)):
        reset = now + hours * 3600
        window = {"kind": "seven_day", "utilization": 0.3, "resetsAt": reset}
        marks = {"fable": now + 200 * 3600} if name in fable_out else {}
        slots[name] = {
            "reading": {"rejected": False, "windows": [window]},
            "readAt": now,
            "probedAt": now,
            "placedSinceRead": 0,
            "modelOutUntil": marks,
        }
    state: dict[str, object] = {"slots": slots, "decisions": {}, "parked": []}
    state["placements"] = {}
    (accounts / "state.json").write_text(json.dumps(state), encoding="utf-8")


def scenario_fable_limit(checks: Checks) -> None:
    """Check the owner's rule (6 Dec 2026) on a real move of a Fable session.

    Fable left on slot 2 only (slot 3 resets sooner but has no Fable): it moves to
    slot 2 and resumes on Fable. Fable out everywhere: it moves to slot 3, the
    soonest reset with room, and resumes on Opus (the resume is rebuilt with
    `--model claude-opus-5-5`).
    """
    cases: tuple[tuple[set[str], str, str], ...] = (
        ({"3"}, "2", FABLE),
        ({"2", "3"}, "3", OPUS),
    )
    for fable_out, slot, model in cases:
        with tempfile.TemporaryDirectory(prefix="vmux-acct-fable-") as directory:
            harness = build_harness(Path(directory), include_default=False)
            app = FakeAppSocket(path=harness.tmp / "app.sock")
            app.start()
            env = base_env(harness, app.path)
            write_fable_state(harness.accounts, fable_out)
            claude = subprocess.Popen(["/bin/sleep", "60"])
            write_session_record(harness, claude.pid, model=FABLE)
            run_mover(harness, env, fable_limit_transcript(), claude.pid)
            claude.kill()
            check_fable_move(checks, harness, app, env, (slot, model))
            app.stop()


def check_fable_move(
    checks: Checks,
    harness: Harness,
    app: FakeAppSocket,
    env: dict[str, str],
    wanted: tuple[str, str],
    logged: tuple[str, str | None] = (SESSION, None),
) -> None:
    """Check one Fable move: one respawn, its log line, then the resumed session.

    `wanted` is (slot, model); `logged` is (session, the log line's model part), the
    part by default ` model=<Opus>` for an Opus move.
    """
    slot, model = wanted
    session, note = logged
    respawns = app.requests("surface.respawn")
    checks.expect(len(respawns) == 1, f"fable to {slot}: respawns {len(respawns)}")
    params = respawns[0].get("params") if respawns else None
    command = str(params.get("command", "")) if isinstance(params, dict) else ""
    if note is None:
        note = f" model={OPUS}" if model == OPUS else ""
    line = f"move session={session} from=1 to={slot}{note}"
    moved = any(line in entry for entry in log_lines(harness))
    checks.expect(moved, f"fable to {slot}: log has {line!r}")
    run(["/bin/sh", "-c", command], respawned_pane_env(harness, env), harness.tmp)
    args = read_text(harness.args_log).splitlines()
    models = [args[i + 1] for i, word in enumerate(args[:-1]) if word == "--model"]
    resumed = "--resume" in args and args[args.index("--resume") + 1] == session
    checks.expect(resumed, f"fable to {slot}: resume of the same id, argv {args}")
    checks.expect(models == [model], f"fable to {slot}: --model {models}, want {model}")
    seen = chosen(read_env(harness.env_log))
    checks.expect(seen == (slot, str(harness.accounts / slot)), f"fable: slot {seen}")


# The live limit record of 6 Dec 2026, 14:32:09Z (polygon lead, account default), cut to
# the fields the reader uses; its stamp and reset are set per run.
LIVE_QUOTA: dict[str, object] = {
    "status": "rejected",
    "rateLimitType": "seven_day",
    "overageStatus": "rejected",
    "isUsingOverage": False,
}
LIVE_LIMIT: dict[str, object] = {
    "uuid": "cd413674-ff2b-4c5e-b961-7f169fddc8bf",
    "type": "assistant",
    "isSidechain": False,
    "isApiErrorMessage": True,
    "error": "rate_limit",
    "apiError": "usage_limit_reached",
    "message": {"model": "<synthetic>"},
}


def iso_stamp(at: float) -> str:
    """Return a transcript timestamp (UTC, milliseconds) for `at` seconds since 1970."""
    return datetime.fromtimestamp(at, UTC).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def live_limit_transcript(limit_at: float) -> str:
    """Return an Opus reply then the live weekly limit record, stamped at `limit_at`."""
    reply = {
        "uuid": "o-reply",
        "timestamp": iso_stamp(limit_at - 19),
        "type": "assistant",
        "isSidechain": False,
        "message": {"model": OPUS},
    }
    quota = {**LIVE_QUOTA, "resetsAt": int(limit_at) + 2 * 86400}
    limit = {**LIVE_LIMIT, "timestamp": iso_stamp(limit_at), "quotaLimits": quota}
    return json.dumps(reply) + "\n" + json.dumps(limit)


def scenario_stale_record_after_relaunch(checks: Checks) -> None:
    """Check 6 Dec 14:33:27Z: a record older than the running process is not charged.

    The seat hit its weekly limit on another account at 14:32:09Z, was relaunched on
    slot 1 69 s later, and the watcher marked slot 1 out for it and moved it away.
    """
    with tempfile.TemporaryDirectory(prefix="vmux-acct-stale-") as directory:
        harness = build_harness(Path(directory), include_default=False)
        app = FakeAppSocket(path=harness.tmp / "app.sock")
        app.start()
        env = base_env(harness, app.path)
        write_fable_state(harness.accounts, set())
        transcript = live_limit_transcript(time.time() - 69)
        claude = subprocess.Popen(["/bin/sleep", "60"])
        write_session_record(harness, claude.pid, model=FABLE)
        run_mover(harness, env, transcript, claude.pid)
        claude.kill()
        lines = log_lines(harness)
        record = LIVE_LIMIT["uuid"]
        reason = '"record written before the running process started"'
        line = f"ignored session={SESSION} slot=1 reason={reason} record={record}"
        checks.expect(any(line in entry for entry in lines), f"stale: no {line!r}")
        marked = [entry for entry in lines if " mark-out " in entry]
        checks.expect(not marked, f"stale: slot charged for another's record {marked}")
        respawns = app.requests("surface.respawn")
        checks.expect(not respawns, f"stale: moved anyway, {len(respawns)} respawns")
        app.stop()


SLEEPER_C = "#include <unistd.h>\nint main(void) { sleep(60); return 0; }\n"
ADOPTED = "e6306aa5-41ec-494d-8146-e2f69b6f80da"


def start_unhooked_claude(harness: Harness) -> subprocess.Popen[bytes]:
    """Start a process named claude as the seat was: --session-id, Fable, no hooks.

    A compiled sleeper, so the kernel's argv names `claude` (a script would name its
    interpreter). It runs in the session's folder with the pane's and slot 1's
    variables.
    """
    binary = harness.tmp / "fakebin/claude"
    binary.parent.mkdir(parents=True, exist_ok=True)
    compiler = ["/usr/bin/cc", "-x", "c", "-", "-o", str(binary)]
    subprocess.run(compiler, input=SLEEPER_C.encode(), check=True, timeout=60)
    argv = [str(binary), "--session-id", ADOPTED, "--model", FABLE]
    pane = {
        "CMUX_SURFACE_ID": "P",
        "CMUX_WORKSPACE_ID": "W",
        SLOT_VAR: str(harness.accounts / "1"),
    }
    return subprocess.Popen(argv, cwd=harness.tmp / "proj", env=pane)


def scenario_adopt_unhooked_fable(checks: Checks) -> None:
    """Check 6 Dec 14:31Z: a Claude with no hooks is adopted and moved back to Fable.

    The seat ran Opus but was launched on Fable; at its weekly limit on slot 1 the
    watcher adopts it, then moves it to slot 2, which still has Fable, on Fable (slot
    3 resets sooner but has no Fable left).
    """
    with tempfile.TemporaryDirectory(prefix="vmux-acct-adopt-") as directory:
        harness = build_harness(Path(directory), include_default=False)
        app = FakeAppSocket(path=harness.tmp / "app.sock")
        app.start()
        env = base_env(harness, app.path)
        write_fable_state(harness.accounts, {"3"})
        claude = start_unhooked_claude(harness)
        time.sleep(1.2)
        folder = harness.tmp / "home/.claude/projects/-proj"
        folder.mkdir(parents=True, exist_ok=True)
        text = live_limit_transcript(time.time()) + "\n"
        (folder / f"{ADOPTED}.jsonl").write_text(text, encoding="utf-8")
        watcher_env = {**app_env(harness, env)}
        for key in ("CMUX_CLAUDE_HOOK_STATE_PATH", "VMUX_CLAUDE_ACCOUNTS_DIR"):
            watcher_env[key] = env[key]
        watch = [env["REAL_CMUX_CLI"], "claude-account", "watch", "--once"]
        run(watch, watcher_env, harness.tmp)
        claude.kill()
        adopted = any(f"adopt session={ADOPTED}" in line for line in log_lines(harness))
        checks.expect(adopted, "adopt: the unhooked session was not adopted")
        logged = (ADOPTED, f" model={FABLE}")
        check_fable_move(checks, harness, app, env, ("2", FABLE), logged)
        app.stop()


def check_restore_keeps_slot(
    checks: Checks, harness: Harness, pane_env: dict[str, str]
) -> None:
    """Check an app restore after the move (replayed variables only) stays on slot 3."""
    moved = read_env(harness.env_log)
    replayed = {key: moved[key] for key in (SLOT_VAR, CHOSEN_VAR) if key in moved}
    restore_env = {**pane_env, **replayed}
    restore_env["PATH"] = (
        f"{harness.tmp / WRAPPER_DIR}:{harness.tmp / 'real-bin'}:{APP_PATH}"
    )
    harness.env_log.unlink(missing_ok=True)
    run_wrapper(harness, restore_env, ["--resume", SESSION])
    seen = chosen(read_env(harness.env_log))
    wanted = ("3", str(harness.accounts / "3"))
    checks.expect(seen == wanted, f"restore after move: stays on slot 3, got {seen}")


def scenario_move_pane_reused(checks: Checks) -> None:
    """Check P1-3: when the failed Claude is gone, the pane is not respawned."""
    with tempfile.TemporaryDirectory(prefix="vmux-acct-gone-") as directory:
        harness = build_harness(Path(directory), include_default=False)
        app = FakeAppSocket(path=harness.tmp / "app.sock")
        app.start()
        env = base_env(harness, app.path)
        gone = subprocess.Popen(["/usr/bin/true"])
        gone.wait()
        write_session_record(harness, gone.pid)
        # The caller's own Claude is alive: it must not stand in for the gone one.
        caller = subprocess.Popen(["/bin/sleep", "60"])
        run_mover(harness, env, real_limit(), caller.pid)
        caller.kill()
        checks.expect(not app.requests("surface.respawn"), "gone: no respawn")
        state = json.loads(read_text(harness.accounts / "state.json") or "{}")
        outcome = state.get("decisions", {}).get(RECORD, {}).get("outcome")
        checks.expect(outcome == "failed", f"gone: decision failed, got {outcome}")
        app.stop()


def scenario_live_run_1(checks: Checks) -> None:
    """Check live run 1: a mover run by hand (no slot variable, caller's pid).

    The session ran on slot 1 (its launch capture says so). The log must blame
    slot 1, not the default login, and `left-running` may only list the failed
    Claude's own children, never those of the caller's Claude.
    """
    with tempfile.TemporaryDirectory(prefix="vmux-acct-live1-") as directory:
        harness = build_harness(Path(directory))
        app = FakeAppSocket(path=harness.tmp / "app.sock")
        app.start()
        env = base_env(harness, app.path)
        failed = subprocess.Popen(["/bin/sleep", "60"])
        write_session_record(harness, failed.pid)
        # The caller's Claude, with a child of its own (an MCP server, say).
        caller = subprocess.Popen(["/bin/sh", "-c", "/bin/sleep 60 & wait"])
        time.sleep(0.3)
        run_mover(harness, env, real_limit(), caller.pid, hook_path=False)
        for process in (failed, caller):
            process.kill()
        lines = log_lines(harness)
        blamed = [line for line in lines if " mark-out " in line]
        checks.expect(
            any(" slot=1 " in line for line in blamed), f"live1: blamed {blamed}"
        )
        default_out = any(" slot=default " in line for line in blamed)
        checks.expect(not default_out, "live1: the default login was marked out")
        state = json.loads(read_text(harness.accounts / "state.json") or "{}")
        default_slot = state.get("slots", {}).get("default", {})
        checks.expect("outUntil" not in default_slot, "live1: default out in state")
        leftover = [line for line in lines if " left-running " in line]
        checks.expect(not leftover, f"live1: caller's processes reported {leftover}")
        app.stop()


def main() -> int:
    """Run every scenario, print each failure, and return 1 on any."""
    if not os.environ.get("CMUX_ACCOUNT_SWITCH_CLI"):
        sys.stderr.write("set CMUX_ACCOUNT_SWITCH_CLI to a CLI built from this tree\n")
        return 2
    checks = Checks()
    scenario_pick(checks)
    scenario_off(checks)
    scenario_move(checks)
    scenario_move_pane_reused(checks)
    scenario_live_run_1(checks)
    scenario_install_a(checks)
    scenario_fable_limit(checks)
    scenario_stale_record_after_relaunch(checks)
    scenario_adopt_unhooked_fable(checks)
    for failure in checks.failures:
        sys.stdout.write(f"FAIL {failure}\n")
    summary = f"{len(checks.failures)} failed\n" if checks.failures else "PASS\n"
    sys.stdout.write(summary)
    return 1 if checks.failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
