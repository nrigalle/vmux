"""Prove persistent terminals come back after a Mac restart and leave no orphans.

Usage: python3 tests/check_local_persistent_recovery.py APP
       [--install-daemon DAEMON] [--plain] [--hold-startup-restore]

APP is copied with its own bundle id, profile, socket and daemon socket folder,
so nothing touches an installed Vmux. One run takes about a minute:
1. bundle: APP carries Resources/bin/cmuxd-local-pty. --install-daemon copies D
   in first, for a red run against a build that lacks it.
2. A persistent workspace runs a mock Claude through the Claude wrapper; its
   SessionStart hook records a resume binding for one session id.
3. An orphan slot (a daemon and an agent that no surface owns) starts beside it.
4. AppKit quit: the daemon and the agent survive it. Both are then killed by
   exact PID, the model of a Mac restart.
5. Relaunch. resume: the mock Claude starts again with --resume <session> in
   the same surface, under a new daemon on the same slot, and takes input.
   sweep: the orphan's daemon and agent end and its folder is removed.
--plain is the control: an ordinary workspace, quit, relaunch, same resume
check (a plain surface's agent dies with the app, so step 4 kills nothing).
--hold-startup-restore holds the first launch's startup restore back (a Debug
build's test hook, the model of a slow signing-secret read) until 2 s after the
step 2 create was sent, so that create always lands inside the startup
transition; the app must wait for restore instead of failing the create.
Prints one RESULT line per verdict and exits 1 when any verdict is False.
"""

import os
import sys
import json
import time
import uuid
import shlex
import ctypes
import signal
import secrets
import plistlib
import tempfile
import threading
import subprocess

from pathlib import Path
from collections.abc import Callable

# With --hold-startup-restore, seconds between sending the step 2 create and
# letting startup restore go on: a create that fails at once fails well before.
HOLD_RELEASE_SECONDS = 2.0

MOCK_CLAUDE = """
import json, os, subprocess, sys
from pathlib import Path
root = Path(__file__).parent
args = sys.argv[1:]
if args in (["--version"], ["-v"]):
    print("2.1.0 (Claude Code)")
    raise SystemExit(0)
flag = "--settings"
settings = next(args[i + 1] if a == flag else a.split("=", 1)[1]
                for i, a in enumerate(args) if a == flag or a.startswith(flag + "="))
if not settings.lstrip().startswith("{"):
    settings = Path(settings).read_text()
starts = json.loads(settings)["hooks"]["SessionStart"]
hook = next(h["command"] for rule in starts for h in rule["hooks"]
            if "session-start" in h.get("command", ""))
surface = os.environ.get("CMUX_SURFACE_ID")
launch = {"pid": os.getpid(), "args": args, "surface": surface}
with (root / "launches.jsonl").open("a") as log:
    log.write(json.dumps(launch) + "\\n")
with (root / "hook.log").open("a") as log:
    hook_input = (root / "hook-input.json").read_text()
    subprocess.run(hook, input=hook_input, text=True, shell=True, stdout=log,
                   stderr=subprocess.STDOUT, timeout=15, check=True)
with (root / "replies").open("a", buffering=1) as replies:
    for line in sys.stdin:
        replies.write(line)
"""


def report(line: str) -> None:
    """Write one line of evidence to stdout at once."""
    _ = sys.stdout.write(line + "\n")
    sys.stdout.flush()


def wait_for(predicate: Callable[[], object], limit: float = 45) -> object:
    """Poll predicate every 100 ms until truthy; return None after limit s."""
    deadline = time.monotonic() + limit
    while time.monotonic() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(0.1)
    return None


def identity(pid: int) -> tuple[str, ...] | None:
    """Return a live process's start time and command, or None once gone."""
    result = subprocess.run(
        ["/bin/ps", "-p", str(pid), "-o", "state=,lstart=,command="],
        capture_output=True,
        text=True,
        timeout=5,
        check=False,
    )
    parts = result.stdout.strip().split(maxsplit=6)
    if result.returncode or len(parts) != 7 or "Z" in parts[0]:
        return None
    return tuple(parts[1:])


def daemon_pids(daemon: Path, slot: str) -> list[int]:
    """Return the PIDs of daemons serving slot with this exact binary."""
    listing = subprocess.run(
        ["/bin/ps", "-ax", "-o", "pid=,command="],
        capture_output=True,
        text=True,
        timeout=5,
        check=True,
    ).stdout
    wanted = f"{daemon} serve --persistent-server --slot {slot}"
    rows = (line.strip().partition(" ") for line in listing.splitlines())
    return [int(pid) for pid, _, command in rows if command.strip() == wanted]


def terminal_pids(pid: int) -> list[int]:
    """Return every process attached to the same terminal as pid."""
    tty = subprocess.run(
        ["/bin/ps", "-p", str(pid), "-o", "tty="],
        capture_output=True,
        text=True,
        timeout=5,
        check=True,
    ).stdout.strip()
    assert tty not in {"", "??"}, f"process {pid} has no terminal"
    listing = subprocess.run(
        ["/bin/ps", "-t", tty, "-o", "pid="],
        capture_output=True,
        text=True,
        timeout=5,
        check=True,
    ).stdout
    return [int(line) for line in listing.split()]


def request_app_quit(pid: int) -> None:
    """Ask AppKit to quit the app with this exact PID, as Cmd-Q does."""
    _ = ctypes.CDLL("/System/Library/Frameworks/AppKit.framework/AppKit")
    objc = ctypes.CDLL("/usr/lib/libobjc.A.dylib")
    objc.objc_getClass.argtypes = [ctypes.c_char_p]
    objc.objc_getClass.restype = ctypes.c_void_p
    objc.sel_registerName.argtypes = [ctypes.c_char_p]
    objc.sel_registerName.restype = ctypes.c_void_p
    send = ("objc_msgSend", objc)
    pointer = ctypes.c_void_p
    find = ctypes.CFUNCTYPE(pointer, pointer, pointer, ctypes.c_int)(send)
    terminate = ctypes.CFUNCTYPE(ctypes.c_bool, pointer, pointer)(send)
    running = find(
        objc.objc_getClass(b"NSRunningApplication"),
        objc.sel_registerName(b"runningApplicationWithProcessIdentifier:"),
        pid,
    )
    assert running, "AppKit does not know the tagged app's PID"
    assert terminate(running, objc.sel_registerName(b"terminate"))


class TaggedApp:
    """A private copy of the app with its own profile, launched on demand."""

    def __init__(self, source: Path, scratch: Path) -> None:
        self.scratch: Path = scratch
        self.app: Path = scratch / "Vmux Recovery Test.app"
        self.bundle_id: str = f"com.cmuxterm.app.debug.vmux-recovery-{os.getpid()}"
        self.profile: Path = scratch / "profile"
        self.socket: Path = scratch / "test.sock"
        self.gui: subprocess.Popen[bytes] | None = None
        _ = subprocess.run(["/bin/cp", "-cR", str(source), str(self.app)], check=True)
        self.daemon: Path = self.app / "Contents/Resources/bin/cmuxd-local-pty"
        self.cli_path: Path = self.app / "Contents/Resources/bin/cmux"
        self.env: dict[str, str] = {}

    @property
    def state_root(self) -> Path:
        """Return the folder where this profile's daemons keep their slots."""
        support = self.profile / "Library/Application Support"
        return support / self.bundle_id / "local-terminals"

    def prepare(self, installed_daemon: Path | None, mock: Path) -> None:
        """Rename the bundle, sign it ad hoc and build its isolated environment."""
        if installed_daemon is not None:
            copy = ["/bin/cp", str(installed_daemon), str(self.daemon)]
            _ = subprocess.run(copy, check=True)
        plist = self.app / "Contents/Info.plist"
        metadata = plistlib.loads(plist.read_bytes())
        metadata.update(CFBundleIdentifier=self.bundle_id, LSUIElement=True)
        _ = plist.write_bytes(plistlib.dumps(metadata))
        _ = subprocess.run(
            ["/usr/bin/codesign", "--force", "--deep", "--sign", "-", str(self.app)],
            check=True,
            capture_output=True,
        )
        self.profile.mkdir(mode=0o700)
        write_profile_settings(self.profile, self.bundle_id)
        self.env = isolated_environment(self, mock)

    def launch(self) -> None:
        """Start the app and wait until its socket answers."""
        executable = (
            self.app
            / "Contents/MacOS"
            / plistlib.loads((self.app / "Contents/Info.plist").read_bytes())[
                "CFBundleExecutable"
            ]
        )
        with (self.scratch / "app.log").open("ab") as log:
            self.gui = subprocess.Popen(
                [str(executable)],
                cwd=self.scratch,
                env=self.env,
                stdout=log,
                stderr=log,
            )
        ready = wait_for(self.answers_ping, limit=90)
        assert ready, "the tagged app never answered on its socket"

    def quit(self) -> None:
        """Quit through AppKit and require a clean exit."""
        assert self.gui is not None
        request_app_quit(self.gui.pid)
        assert self.gui.wait(timeout=45) == 0, "the tagged app did not quit cleanly"

    def cli(self, *args: str) -> subprocess.CompletedProcess[str]:
        """Run the bundled CLI against this app's socket."""
        return subprocess.run(
            [str(self.cli_path), "--socket", str(self.socket), *args],
            env=self.env,
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )

    def answers_ping(self) -> bool:
        """Return whether the app's socket exists and answers ping."""
        return self.socket.exists() and self.cli_ok("ping")

    def cli_ok(self, *args: str) -> bool:
        """Return whether a CLI call succeeded."""
        return self.cli(*args).returncode == 0


def write_profile_settings(profile: Path, bundle_id: str) -> None:
    """Turn off quit confirmation and telemetry for the private profile."""
    settings = profile / ".config/cmux"
    settings.mkdir(parents=True)
    quiet = {"confirmQuit": "never", "sendAnonymousTelemetry": False}
    _ = (settings / "cmux.json").write_text(json.dumps({"app": quiet}))
    preferences = profile / "Library/Preferences"
    preferences.mkdir(parents=True)
    _ = (preferences / f"{bundle_id}.plist").write_bytes(plistlib.dumps(quiet))


def isolated_environment(app: TaggedApp, mock: Path) -> dict[str, str]:
    """Return the app's environment: private profile, socket and mock Claude.

    PATH holds only system folders, so no real agent can be found; the wrapper
    reaches the mock through CMUX_CUSTOM_CLAUDE_PATH.
    """
    dropped = ("CMUX_", "VMUX_", "DYLD_", "XCTest", "GH_", "GITHUB_", "ANTHROPIC_")
    # This checker may itself run inside a Vmux pane or a Claude session.
    dropped += ("CLAUDE", "GHOSTTY_", "TERM_PROGRAM", "TERMINFO", "__CF")
    env = {k: v for k, v in os.environ.items() if not k.startswith(dropped)}
    profile = app.profile
    return env | {
        "HOME": str(profile),
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "CMUX_TAG": f"vmux-recovery-{os.getpid()}",
        "CMUX_BUNDLE_ID": app.bundle_id,
        "CMUX_SOCKET_MODE": "password",
        "CMUX_SOCKET_ENABLE": "1",
        "CMUX_SOCKET_PATH": str(app.socket),
        "CODEX_HOME": str(profile / "codex"),
        "CMUX_HEADLESS_TESTS": "1",
        "XDG_DATA_HOME": str(profile / ".local/share"),
        "VMUX_TEAMS_DIR": str(profile / "teams"),
        "XDG_CONFIG_HOME": str(profile / ".config"),
        "CFFIXED_USER_HOME": str(profile),
        "CLAUDE_CONFIG_DIR": str(profile / "claude"),
        "CMUX_DEV_BACKEND_MODE": "local",
        "CMUX_SOCKET_PASSWORD": secrets.token_urlsafe(),
        "CLAUDE_TRACE_DATA_DIR": str(profile / "names"),
        "CMUX_TRACE_STORAGE_DIR": str(profile / "trace"),
        "CMUX_CUSTOM_CLAUDE_PATH": str(mock),
        "CMUX_AGENT_JOURNAL_PATH": str(profile / "journal.sqlite3"),
        "CMUX_CLI_SENTRY_DISABLED": "1",
        "VMUX_CLAUDE_ACCOUNTS_DIR": str(profile / "accounts"),
        "CMUX_AGENT_HOOK_STATE_DIR": str(profile / "hooks"),
        "CMUX_ALLOW_SOCKET_OVERRIDE": "1",
        "CMUX_REMOTE_DAEMON_SOCKET_DIR": str(app.scratch / "s"),
    }


def make_mock_claude(scratch: Path, session: str) -> Path:
    """Write the mock Claude and its SessionStart hook input; return its path."""
    root = scratch / "mock"
    root.mkdir()
    transcript = root / f"{session}.jsonl"
    message = {"role": "user", "content": "Recovery test"}
    line = {
        "type": "user",
        "message": message,
        "sessionId": session,
        "cwd": str(scratch),
    }
    _ = transcript.write_text(json.dumps(line) + "\n")
    hook_input = {
        "cwd": str(scratch),
        "source": "resume",
        "session_id": session,
        "hook_event_name": "SessionStart",
        "transcript_path": str(transcript),
    }
    _ = (root / "hook-input.json").write_text(json.dumps(hook_input))
    mock = root / "claude"
    _ = mock.write_text(f"#!{sys.executable}\n{MOCK_CLAUDE}")
    mock.chmod(0o700)
    return mock


def launches(mock: Path) -> list[dict[str, object]]:
    """Return every launch the mock Claude recorded, oldest first."""
    log = mock.parent / "launches.jsonl"
    if not log.is_file():
        return []
    return [json.loads(line) for line in log.read_text().splitlines() if line]


def start_agent(app: TaggedApp, session: str, *, persistent: bool) -> tuple[str, str]:
    """Create a workspace running the mock through the wrapper; return its ids."""
    account = app.scratch / "account"
    account.mkdir(exist_ok=True)
    inner = (
        f"export CLAUDE_SECURESTORAGE_CONFIG_DIR={shlex.quote(str(account))}; "
        "export VMUX_CLAUDE_ACCOUNT=fixture; "
        'export PATH="$CMUX_AGENT_COMMAND_SHIM_ROOT:/usr/bin:/bin"; '
        'test -x "$CMUX_CLAUDE_WRAPPER_SHIM" || exit 98; '
        f'exec "$CMUX_CLAUDE_WRAPPER_SHIM" --resume {shlex.quote(session)}'
    )
    login = 'exec "${SHELL:-/bin/zsh}" -l -i -c "$1"'
    wrapped = f"/bin/sh -c {shlex.quote(inner)}"
    command = shlex.join(["/bin/sh", "-c", login, "vmux-recovery", wrapped])
    options = ["--persistent"] if persistent else []
    began = time.monotonic()
    created = app.cli(
        "--json",
        "--id-format",
        "uuids",
        "workspace",
        "create",
        "--name",
        "Recovery",
        "--cwd",
        str(app.scratch),
        "--command",
        command,
        "--focus",
        "true",
        *options,
    )
    took = time.monotonic() - began
    report(f"workspace create exited {created.returncode} in {took:.1f} s")
    assert created.returncode == 0, created.stderr
    reply = json.loads(created.stdout)
    return reply["workspace_id"], reply["surface_id"]


def answers_input(app: TaggedApp, mock: Path, workspace: str) -> bool:
    """Type a fresh token into the workspace and wait for the mock to echo it."""
    token = secrets.token_hex(8)
    sent = app.cli_ok("send", "--workspace", workspace, token)
    entered = sent and app.cli_ok("send-key", "--workspace", workspace, "enter")
    replies = mock.parent / "replies"
    echoed = wait_for(lambda: replies.is_file() and token in replies.read_text())
    return bool(entered and echoed)


def start_orphan(app: TaggedApp) -> tuple[str, int, int]:
    """Start a slot no surface owns: its daemon and agent outlive the attachment."""
    slot = f"orphan-{uuid.uuid4()}"
    marker = app.scratch / "orphan.pid"
    script = f"echo $$ > {shlex.quote(str(marker))}; exec sleep 600"
    client = subprocess.Popen(
        [
            str(app.daemon),
            "local-pty",
            "attach",
            "--state-dir",
            str(app.state_root),
            "--slot",
            slot,
            "--command",
            script,
        ],
        env=app.env,
        stdin=subprocess.PIPE,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    started = wait_for(lambda: marker.is_file() and marker.read_text().strip())
    assert started, "no orphan agent"
    agent = int(marker.read_text().strip())
    daemons = daemon_pids(app.daemon, slot)
    assert len(daemons) == 1, daemons
    client.kill()
    _ = client.wait(timeout=5)
    assert identity(agent), "the orphan agent ended with its attachment"
    return slot, daemons[0], agent


def owned_slot(app: TaggedApp, orphan: str | None) -> str:
    """Return the one slot folder the app created for the persistent workspace."""
    folders = sorted(app.state_root.glob("local-v1/*"))
    slots = [folder.name for folder in folders if folder.name != orphan]
    assert len(slots) == 1, slots
    return slots[0]


def resumed(
    app: TaggedApp, mock: Path, surface: str, session: str
) -> dict[str, object] | None:
    """Return the mock's relaunch in the same surface with --resume session."""
    records = launches(mock)
    if len(records) < 2:
        return None
    last = records[-1]
    args = last["args"]
    assert isinstance(args, list)
    same_surface = str(last["surface"]).lower() == surface.lower()
    pid = last["pid"]
    alive = isinstance(pid, int) and identity(pid) is not None
    has_resume = "--resume" in args and session in args
    return last if same_surface and alive and has_resume and app.gui else None


def verdict(name: str, *, passed: bool, detail: str) -> bool:
    """Print one RESULT line and return the verdict."""
    report(f"RESULT {name}: {passed} ({detail})")
    return passed


def model_restart(app: TaggedApp, slot: str, agent: int) -> None:
    """Kill the slot's daemon and every process of its terminal, by exact PID.

    That is what a Mac restart does to a persistent terminal after the app quit.
    """
    daemons = daemon_pids(app.daemon, slot)
    assert identity(agent), "the agent did not survive quit"
    assert len(daemons) == 1, daemons
    terminal = terminal_pids(agent)
    for pid in (daemons[0], *terminal):
        os.kill(pid, signal.SIGKILL)
    assert wait_for(lambda: all(identity(pid) is None for pid in terminal))
    assert wait_for(lambda: not daemon_pids(app.daemon, slot))
    report(f"quit; killed daemon {daemons[0]} and terminal {terminal} (restart)")


def check_resume(
    app: TaggedApp, mock: Path, ids: tuple[str, str], session: str, slot: str | None
) -> bool:
    """Wait for the agent's relaunch in the same surface; return the verdict."""
    workspace, surface = ids
    relaunch = wait_for(lambda: resumed(app, mock, surface, session), limit=60)
    detail = f"relaunch {relaunch}" if relaunch else f"launches {launches(mock)}"
    if relaunch and slot is not None:
        new_daemons = daemon_pids(app.daemon, slot)
        detail += f"; daemons on slot {slot}: {new_daemons}"
        relaunch = new_daemons and answers_input(app, mock, workspace)
    return verdict("resume", passed=bool(relaunch), detail=detail)


def check_orphan_swept(app: TaggedApp, orphan: tuple[str, int, int]) -> bool:
    """Wait for the orphan's daemon, agent and folder to go; return the verdict."""
    name, daemon, agent = orphan
    gone = wait_for(
        lambda: identity(agent) is None
        and identity(daemon) is None
        and not (app.state_root / "local-v1" / name).exists(),
        limit=30,
    )
    detail = f"orphan daemon {daemon} agent {agent}"
    return verdict("sweep", passed=bool(gone), detail=detail)


def run_restart(app: TaggedApp, mock: Path, session: str, *, plain: bool) -> list[bool]:
    """Drive steps 2 to 5 for session and return the verdicts."""
    workspace, surface = start_agent(app, session, persistent=not plain)
    assert wait_for(lambda: launches(mock)), "the mock Claude never started"
    first_pid = launches(mock)[0]["pid"]
    assert isinstance(first_pid, int)
    report(f"agent {first_pid} started in surface {surface}")
    assert answers_input(app, mock, workspace), "the first agent took no input"
    orphan = None if plain else start_orphan(app)
    slot = None if orphan is None else owned_slot(app, orphan[0])
    app.quit()
    if slot is not None:
        model_restart(app, slot, first_pid)
    app.launch()
    results = [check_resume(app, mock, (workspace, surface), session, slot)]
    if orphan is not None:
        results.append(check_orphan_swept(app, orphan))
    try:
        closed = app.cli("workspace", "close", workspace, "--force")
        report(f"workspace close exited {closed.returncode}")
    except subprocess.TimeoutExpired:
        # clean_up still closes every slot and stops the app.
        report("workspace close did not answer within 10 s")
    return results


def clean_up(app: TaggedApp) -> None:
    """Stop the app and close every slot of the private profile."""
    if app.gui is not None and app.gui.poll() is None:
        app.gui.terminate()
        _ = app.gui.wait(timeout=20)
    for folder in app.state_root.glob("local-v1/*"):
        _ = subprocess.run(
            [
                str(app.daemon),
                "local-pty",
                "close",
                "--state-dir",
                str(app.state_root),
                "--slot",
                folder.name,
            ],
            env=app.env,
            capture_output=True,
            timeout=15,
            check=False,
        )


def hold_startup_restore(app: TaggedApp) -> Path:
    """Create the file a Debug app's startup restore waits on; return it."""
    hold = app.scratch / "restore-hold"
    hold.touch()
    app.env["CMUX_DEBUG_STARTUP_RESTORE_HOLD_FILE"] = str(hold)
    return hold


def main() -> int:
    """Run the recovery checks once on a private copy of APP."""
    source = Path(sys.argv[1]).resolve(strict=True)
    arguments = sys.argv[2:]
    plain = "--plain" in arguments
    installed = None
    if "--install-daemon" in arguments:
        given = arguments[arguments.index("--install-daemon") + 1]
        installed = Path(given).resolve(strict=True)
    hold_restore = "--hold-startup-restore" in arguments
    with tempfile.TemporaryDirectory(prefix="vmux-rec-", dir="/private/tmp") as folder:
        scratch = Path(folder)
        app = TaggedApp(source, scratch)
        bundled = app.daemon.is_file() and os.access(app.daemon, os.X_OK)
        results = [verdict("bundle", passed=bundled or plain, detail=str(app.daemon))]
        session = str(uuid.uuid4())
        mock = make_mock_claude(scratch, session)
        app.prepare(installed, mock)
        hold = hold_startup_restore(app) if hold_restore else None
        try:
            app.launch()
            if hold is not None:
                # The step 2 create goes out next; restore resumes after it.
                release = threading.Timer(HOLD_RELEASE_SECONDS, hold.unlink)
                release.start()
            results += run_restart(app, mock, session, plain=plain)
        finally:
            clean_up(app)
            log = scratch / "app.log"
            tail = log.read_text(errors="replace")[-1500:] if log.is_file() else ""
            report(f"app log tail: {tail}")
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
