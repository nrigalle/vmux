"""Test a tagged scratch Vmux app. Usage: this_script APP DAEMON --product."""

import ctypes
import json
import os
from pathlib import Path
import plistlib
import secrets
import shlex
import signal
import subprocess
import sys
import tempfile
import time
import uuid

source = Path(sys.argv[1]).resolve(strict=True)
assert source.suffix == ".app"
transport = Path(sys.argv[2]).resolve(strict=True) if len(sys.argv) > 2 else None
product = "--product" in sys.argv[3:]
rotation = "--rotation" in sys.argv[3:]
assert not rotation or product
evidence = os.environ.get("VMUX_PERSISTENCE_LOG_DIR")


def wait_for(predicate, limit=45):
    deadline = time.monotonic() + limit
    while time.monotonic() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(0.1)
    raise RuntimeError("The isolated process did not reach the expected state")


def process_record(pid):
    result = subprocess.run(["/bin/ps", "-p", str(pid), "-o", "state=,lstart=,command="],
                            capture_output=True, text=True, timeout=5)
    fields = result.stdout.strip().split(maxsplit=6)
    if result.returncode or len(fields) != 7 or "Z" in fields[0]:
        return None
    return tuple(fields[1:])


def request_app_quit(pid):
    ctypes.CDLL("/System/Library/Frameworks/AppKit.framework/AppKit")
    objc = ctypes.CDLL("/usr/lib/libobjc.A.dylib")
    objc.objc_getClass.argtypes = [ctypes.c_char_p]
    objc.objc_getClass.restype = ctypes.c_void_p
    objc.sel_registerName.argtypes = [ctypes.c_char_p]
    objc.sel_registerName.restype = ctypes.c_void_p
    select = objc.sel_registerName
    find = ctypes.CFUNCTYPE(ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int)(("objc_msgSend", objc))
    terminate = ctypes.CFUNCTYPE(ctypes.c_bool, ctypes.c_void_p, ctypes.c_void_p)(("objc_msgSend", objc))
    running_app = find(objc.objc_getClass(b"NSRunningApplication"),
                       select(b"runningApplicationWithProcessIdentifier:"), pid)
    assert running_app and terminate(running_app, select(b"terminate")), "AppKit rejected the exact app PID"


def make_claude_fixture(scratch, account, session_id):
    """Run the injected SessionStart hook from a fake Claude executable."""
    directory = scratch / account
    directory.mkdir()
    account_dir = directory / "account"
    account_dir.mkdir()
    transcript = directory / f"{session_id}.jsonl"
    transcript.write_text(json.dumps({
        "type": "user", "message": {"role": "user", "content": "Synthetic account move"},
        "sessionId": session_id, "cwd": str(scratch),
    }) + "\n")
    (directory / "hook-input.json").write_text(json.dumps({
        "session_id": session_id, "hook_event_name": "SessionStart", "source": "resume",
        "cwd": str(scratch), "transcript_path": str(transcript),
    }))
    mock_claude = directory / "claude"
    mock_claude.write_text(f"#!{sys.executable}\n" + '''\
import json
import os
from pathlib import Path
import subprocess
import sys
import traceback

root = Path(__file__).parent
def record_error(kind, error, frames):
    with (root / "probe-error.log").open("w") as log:
        traceback.print_exception(kind, error, frames, file=log)
    sys.__excepthook__(kind, error, frames)

sys.excepthook = record_error
args = sys.argv[1:]
if args in (["--version"], ["-v"]):
    print("2.1.0 (Claude Code)")
    raise SystemExit(0)
settings = next(args[index + 1] if argument == "--settings" else argument.split("=", 1)[1]
                for index, argument in enumerate(args)
                if argument == "--settings" or argument.startswith("--settings="))
configuration = json.loads(settings if settings.lstrip().startswith("{") else Path(settings).read_text())
hooks = configuration["hooks"]["SessionStart"]
command = next(hook["command"] for rule in hooks for hook in rule["hooks"]
               if "session-start" in hook.get("command", ""))
assert int(os.environ["CMUX_CLAUDE_PID"]) == os.getpid()
(root / "agent.pid").write_text(str(os.getpid()))
observed = {
    "args": args,
    "account": os.environ.get("VMUX_CLAUDE_ACCOUNT"),
    "secure_config": os.environ.get("CLAUDE_SECURESTORAGE_CONFIG_DIR"),
    "surface": os.environ.get("CMUX_SURFACE_ID"),
    "stable_surface": os.environ.get("CMUX_STABLE_SURFACE_ID"),
}
temporary = root / "launch.tmp"
temporary.write_text(json.dumps(observed))
temporary.replace(root / "launch.json")
with (root / "hook.log").open("w") as log:
    subprocess.run(command, input=(root / "hook-input.json").read_text(),
                   text=True, shell=True, stdout=log, stderr=subprocess.STDOUT,
                   timeout=15, check=True)
with (root / "replies").open("a", buffering=1) as replies:
    for line in sys.stdin:
        replies.write(line)
''')
    mock_claude.chmod(0o700)
    inner = (
        f"export CLAUDE_SECURESTORAGE_CONFIG_DIR={shlex.quote(str(account_dir))}; "
        f"export VMUX_CLAUDE_ACCOUNT={shlex.quote(account)}; "
        f"export CMUX_CUSTOM_CLAUDE_PATH={shlex.quote(str(mock_claude))}; "
        'export PATH="$CMUX_AGENT_COMMAND_SHIM_ROOT:/usr/bin:/bin"; '
        'test -x "$CMUX_CLAUDE_WRAPPER_SHIM" || exit 98; '
        f'exec "$CMUX_CLAUDE_WRAPPER_SHIM" --resume {shlex.quote(session_id)}'
    )
    login_shell = 'exec "${SHELL:-/bin/zsh}" -l -i -c "$1"'
    start = shlex.join(["/bin/sh", "-c", login_shell, "vmux-account-move",
                       shlex.join(["/bin/sh", "-c", inner])])
    return directory, mock_claude, start, inner


with tempfile.TemporaryDirectory(prefix="vmux-persist-red-", dir="/private/tmp") as directory:
    scratch = Path(directory)
    app = scratch / "Vmux Persistence Test.app"
    subprocess.run(["/bin/cp", "-cR", str(source), str(app)], check=True)
    identity = f"vmux-herdr-persist-{os.getpid()}"
    bundle_id = f"com.cmuxterm.app.debug.{identity}"
    plist = app / "Contents/Info.plist"
    metadata = plistlib.loads(plist.read_bytes())
    executable = app / "Contents/MacOS" / metadata["CFBundleExecutable"]
    metadata.update(CFBundleIdentifier=bundle_id, CFBundleName="Vmux Persistence Test", LSUIElement=True)
    plist.write_bytes(plistlib.dumps(metadata))
    if product:
        bundled = app / "Contents/Resources/bin/cmuxd-local-pty"
        subprocess.run(["/bin/cp", str(transport), str(bundled)], check=True)
    subprocess.run(["/usr/bin/codesign", "--force", "--deep", "--sign", "-", str(app)],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    profile = scratch / "profile"
    profile.mkdir(mode=0o700)
    socket_path = scratch / "test.sock"
    env = {key: value for key, value in os.environ.items()
           if not key.startswith(("CMUX_", "VMUX_", "DYLD_", "XCTest", "GH_", "GITHUB_", "ANTHROPIC_", "OPENAI_"))}
    env.update(
        CFFIXED_USER_HOME=str(profile), CMUX_BUNDLE_ID=bundle_id, CMUX_TAG=identity,
        CMUX_SOCKET_PATH=str(socket_path), CMUX_ALLOW_SOCKET_OVERRIDE="1", CMUX_SOCKET_ENABLE="1",
        CMUX_SOCKET_MODE="password", CMUX_SOCKET_PASSWORD=secrets.token_urlsafe(),
        CMUX_TEST_PROCESS="1", CMUX_HEADLESS_TESTS="1", CMUX_CLI_SENTRY_DISABLED="1",
        CMUX_DEV_BACKEND_MODE="local", VMUX_TEAMS_DIR=str(profile / "teams"),
        VMUX_CLAUDE_ACCOUNTS_DIR=str(profile / "accounts"), CMUX_TRACE_STORAGE_DIR=str(profile / "trace"),
        CLAUDE_TRACE_DATA_DIR=str(profile / "names"), CMUX_AGENT_HOOK_STATE_DIR=str(profile / "hooks"),
        CMUX_AGENT_JOURNAL_PATH=str(profile / "journal.sqlite3"),
    )
    env["CMUX_REMOTE_DAEMON_SOCKET_DIR"] = str(scratch / "pty-sockets")
    if product:
        env.pop("CMUX_TEST_PROCESS")
        env.update(HOME=str(profile), XDG_CONFIG_HOME=str(profile / ".config"),
                   XDG_DATA_HOME=str(profile / ".local/share"),
                   CODEX_HOME=str(profile / "codex"), CLAUDE_CONFIG_DIR=str(profile / "claude"))
        settings = profile / ".config/cmux"
        settings.mkdir(parents=True)
        (settings / "cmux.json").write_text(json.dumps({
            "app": {"confirmQuit": "never", "sendAnonymousTelemetry": False},
        }))
        preferences = profile / "Library/Preferences"
        preferences.mkdir(parents=True)
        (preferences / f"{bundle_id}.plist").write_bytes(plistlib.dumps({
            "confirmQuit": "never", "sendAnonymousTelemetry": False,
        }))
    cli = app / "Contents/Resources/bin/cmux"
    assert cli.is_file(), cli

    def request(*args):
        return subprocess.run([str(cli), "--socket", str(socket_path), *args], env=env,
                              capture_output=True, text=True, timeout=6)

    marker = scratch / "synthetic-agent.pid"
    replies = scratch / "agent-replies"
    routing = scratch / "agent-routing"
    startup_arguments = scratch / "agent-arguments"
    session_id = str(uuid.uuid4())
    agent_program = scratch / "synthetic-agent.sh"
    agent_program.write_text(
        "#!/bin/sh\n" + f"printf '%s\\n' \"$$\" > {shlex.quote(str(marker))}\n"
        + 'printf "%s\\n" "$CMUX_WORKSPACE_ID" "$CMUX_SURFACE_ID" "$CMUX_STABLE_SURFACE_ID" "$PWD" '
        + f'> {shlex.quote(str(routing))}\n'
        + f'command -v claude >> {shlex.quote(str(routing))}\n'
        + f'command -v codex >> {shlex.quote(str(routing))}\n'
        + 'printf "%s\\n" "$CMUX_CLAUDE_WRAPPER_SHIM_ROOT" "$CMUX_AGENT_COMMAND_SHIM_ROOT" '
        + f'>> {shlex.quote(str(routing))}\n'
        + f'printf "%s\\n" "$@" > {shlex.quote(str(startup_arguments))}\n'
        + f"while IFS= read -r line; do printf '%s\\n' \"$line\" >> {shlex.quote(str(replies))}; done\n"
    )
    agent_program.chmod(0o700)
    local_pty = [str(transport), "local-pty"] if transport else []
    slot_args = ["--state-dir", str(scratch / "pty-state"), "--slot", "tagged-fixture"]

    def create(command, *options):
        response = request("--json", "--id-format", "uuids", "workspace", "create", "--name",
                           "Persistence test", "--cwd", str(scratch), "--command", command, "--focus", "true",
                           *options)
        assert response.returncode == 0, response.stderr
        return json.loads(response.stdout)

    def startup(*options):
        return "exec " + shlex.join([*local_pty, "attach", *slot_args, *options])

    def input_to(workspace):
        expected = secrets.token_hex(8)
        for args in (("send", expected), ("send-key", "enter")):
            result = request(args[0], "--workspace", workspace, args[1])
            assert result.returncode == 0, result.stderr
        wait_for(lambda: replies.is_file() and expected in replies.read_text().splitlines())
        assert process_record(agent_pid) == agent_identity
        assert int(marker.read_text().strip()) == agent_pid

    def surface_available(workspace, surface):
        result = request("--json", "--id-format", "uuids", "list-pane-surfaces", "--workspace", workspace)
        return result.returncode == 0 and surface.lower() in result.stdout.lower()

    def resume_record(workspace, surface):
        response = request("--json", "surface", "resume", "show",
                           "--workspace", workspace, "--surface", surface)
        if response.returncode != 0:
            return None
        binding = json.loads(response.stdout).get("resume_binding")
        return binding if isinstance(binding, dict) else None

    def claude_binding(workspace, surface):
        binding = resume_record(workspace, surface)
        if (binding and binding.get("source") == "agent-hook" and binding.get("kind") == "claude"
                and str(binding.get("checkpoint_id")).lower() == session_id):
            command = binding.get("command") or ""
            assert "--resume" in command and session_id in command.lower(), binding
            return binding
        return None

    def check_claude_launch(fixture, account, surface):
        launch = fixture / "launch.json"
        wait_for(launch.is_file)
        observed = json.loads(launch.read_text())
        assert observed["account"] == account, observed
        assert Path(observed["secure_config"]).resolve() == fixture / "account", observed
        assert observed["surface"].lower() == surface.lower(), observed
        resume_index = observed["args"].index("--resume")
        assert observed["args"][resume_index + 1] == session_id, observed
        return observed["stable_surface"]

    def owned_daemon_records():
        if not product:
            return []
        result = subprocess.run(["/bin/ps", "-ax", "-o", "pid=,command="],
                                capture_output=True, text=True, timeout=5, check=True)
        prefix = str(bundled) + " serve --persistent-server --slot "
        matches = [line.strip().split(maxsplit=1) for line in result.stdout.splitlines()]
        return [(int(parts[0]), process_record(int(parts[0])))
                for parts in matches if len(parts) == 2 and parts[1].startswith(prefix)]

    agent_pid = None
    agent_identity = None
    receipt = ("vmux-persist-native-app.log" if product else
               "vmux-persist-fixture-app.log" if transport else "vmux-persist-red-app.log")
    logs = Path(evidence) if evidence else scratch
    with (logs / receipt).open("w") as log:
        gui = subprocess.Popen([str(executable)], cwd=scratch, env=env, stdout=log, stderr=subprocess.STDOUT)
        try:
            def ping():
                assert gui.poll() is None, f"The tagged GUI exited before readiness: {gui.returncode}"
                return socket_path.exists() and request("ping").returncode == 0
            wait_for(ping, limit=90)
            command = f"exec /bin/sh {shlex.quote(str(agent_program))}"
            if rotation:
                first, agent_program, command, _ = make_claude_fixture(scratch, "fixture-original", session_id)
                marker, replies = first / "agent.pid", first / "replies"
                created = create(command, "--persistent")
            elif product:
                launcher = scratch / "launch-agent.sh"
                launcher.write_text(
                    "#!/bin/sh\n"
                    + f"export CMUX_CUSTOM_CODEX_PATH={shlex.quote(str(agent_program))}\n"
                    + 'export PATH="$CMUX_AGENT_COMMAND_SHIM_ROOT:/usr/bin:/bin"\n'
                    + 'test -x "$CMUX_CODEX_WRAPPER_SHIM" || exit 98\n'
                    + f'exec "$CMUX_CODEX_WRAPPER_SHIM" resume {shlex.quote(session_id)}\n'
                )
                created = create(f"exec /bin/sh {shlex.quote(str(launcher))}", "--persistent")
            else:
                created = create(startup("--command", command) if transport else command)
            workspace = created["workspace_id"]
            surface = created["surface_id"]
            wait_for(lambda: marker.is_file() and marker.stat().st_size > 0)
            agent_pid = int(marker.read_text().strip())
            agent_identity = process_record(agent_pid)
            assert agent_identity and str(agent_program) in agent_identity[-1]
            if rotation:
                stable_id = check_claude_launch(first, "fixture-original", surface)
                original_resume_record = wait_for(lambda: claude_binding(workspace, surface))
                input_to(workspace)
            elif product:
                wait_for(lambda: routing.is_file() and len(routing.read_text().splitlines()) >= 8)
                workspace_id, surface_id, stable_id, cwd, claude, codex, claude_root, agent_root = (
                    routing.read_text().splitlines()
                )
                assert workspace_id.lower() == workspace.lower(), (workspace_id, workspace)
                assert surface_id.lower() == surface.lower(), (surface_id, surface)
                assert stable_id and Path(cwd).resolve() == scratch
                assert Path(claude) == Path(claude_root) / "claude", (claude, claude_root)
                assert Path(codex) == Path(agent_root) / "codex", (codex, agent_root)
                wait_for(lambda: startup_arguments.is_file() and session_id in startup_arguments.read_text())
                original_arguments = startup_arguments.read_text()
                original_resume_record = resume_record(workspace, surface)
                if original_resume_record is None:
                    seeded = request(
                        "--json", "surface", "resume", "set", "--workspace", workspace, "--surface", surface,
                        "--kind", "codex", "--checkpoint-id", session_id, "--", "/usr/bin/false",
                    )
                    assert seeded.returncode == 0, seeded.stderr
                    original_resume_record = resume_record(workspace, surface)
                assert original_resume_record and session_id in json.dumps(original_resume_record)
                input_to(workspace)
            print(f"Before crash: tagged GUI PID {gui.pid}, synthetic agent PID {agent_pid}", flush=True)

            gui.kill()
            assert gui.wait(timeout=10) == -signal.SIGKILL
            end = time.monotonic() + 2
            while time.monotonic() < end and process_record(agent_pid) == agent_identity:
                time.sleep(0.1)
            if process_record(agent_pid) != agent_identity:
                print("RED: the synthetic terminal process exited with its owning GUI.", flush=True)
                sys.exit(1)
            print("The same synthetic terminal process survived the GUI crash.", flush=True)
            if transport:
                gui = subprocess.Popen([str(executable)], cwd=scratch, env=env, stdout=log, stderr=subprocess.STDOUT)
                wait_for(ping, limit=90)
                if product:
                    wait_for(lambda: surface_available(workspace, surface))
                    assert session_id in json.dumps(resume_record(workspace, surface))
                else:
                    workspace = create(startup("--existing"))["workspace_id"]
                input_to(workspace)
                print("The relaunched tagged GUI delivered interactive input to the original process.", flush=True)
                if product:
                    request_app_quit(gui.pid)
                    assert gui.wait(timeout=45) == 0
                    assert process_record(agent_pid) == agent_identity
                    gui = subprocess.Popen([str(executable)], cwd=scratch, env=env,
                                           stdout=log, stderr=subprocess.STDOUT)
                    wait_for(ping, limit=90)
                    wait_for(lambda: surface_available(workspace, surface))
                    input_to(workspace)
                    if not rotation:
                        assert startup_arguments.read_text() == original_arguments
                    assert session_id in json.dumps(resume_record(workspace, surface))
                    print("An AppKit quit preserved the same workspace, surface and agent.", flush=True)
                    if rotation:
                        original_daemons = owned_daemon_records()
                        assert len(original_daemons) == 1 and original_daemons[0][1]
                        previous_daemon, previous_daemon_identity = original_daemons[0]
                        next_agent, agent_program, command, inner = make_claude_fixture(
                            scratch, "fixture-next", session_id
                        )
                        respawn = request("--json", "rpc", "surface.respawn", json.dumps({
                            "workspace_id": workspace, "surface_id": surface, "command": command,
                            "tmux_start_command": inner, "focus": False,
                        }))
                        assert respawn.returncode == 0, respawn.stderr
                        assert surface.lower() in respawn.stdout.lower()
                        wait_for(lambda: process_record(agent_pid) != agent_identity)
                        wait_for(lambda: process_record(previous_daemon) != previous_daemon_identity)
                        marker, replies = next_agent / "agent.pid", next_agent / "replies"
                        wait_for(lambda: marker.is_file() and marker.stat().st_size > 0)
                        agent_pid = int(marker.read_text().strip())
                        agent_identity = process_record(agent_pid)
                        assert agent_identity and str(agent_program) in agent_identity[-1]
                        assert check_claude_launch(next_agent, "fixture-next", surface) == stable_id
                        wait_for(lambda: claude_binding(workspace, surface))
                        input_to(workspace)
                        print("The account-move RPC reaped the first daemon and published the replacement Claude binding.",
                              flush=True)
                        gui.kill()
                        assert gui.wait(timeout=10) == -signal.SIGKILL
                        assert process_record(agent_pid) == agent_identity
                        gui = subprocess.Popen([str(executable)], cwd=scratch, env=env,
                                               stdout=log, stderr=subprocess.STDOUT)
                        wait_for(ping, limit=90)
                        wait_for(lambda: surface_available(workspace, surface))
                        wait_for(lambda: claude_binding(workspace, surface))
                        input_to(workspace)
                        print("The rotated Claude process survived a GUI crash and accepted input on the same surface.",
                              flush=True)
                    daemons = owned_daemon_records()
                    assert len(daemons) == 1 and daemons[0][1]
                    closed = request("workspace", "close", workspace, "--force")
                    assert closed.returncode == 0, closed.stderr
                else:
                    subprocess.run([*local_pty, "close", *slot_args], env=env, check=True, timeout=12)
                wait_for(lambda: process_record(agent_pid) != agent_identity)
                if product:
                    daemon_pid, daemon_identity = daemons[0]
                    wait_for(lambda: process_record(daemon_pid) != daemon_identity)
                print("Explicit daemon close reaped the process.", flush=True)
        except Exception:
            if rotation:
                for fixture in (scratch / "fixture-original", scratch / "fixture-next"):
                    for name in ("probe-error.log", "hook.log", "launch.json"):
                        receipt_file = fixture / name
                        if receipt_file.is_file():
                            print(f"{fixture.name}/{name}: {receipt_file.read_text()[-2000:]}", flush=True)
            raise
        finally:
            if gui.poll() is None:
                gui.terminate()
                gui.wait(timeout=10)
            if product and transport:
                support = profile / "Library/Application Support" / bundle_id / "local-terminals"
                for token in support.rglob("auth.token") if support.is_dir() else ():
                    subprocess.run([*local_pty, "close", "--state-dir", str(support),
                                    "--slot", token.parent.name], env=env, timeout=12)
                for pid, identity in owned_daemon_records():
                    if identity and process_record(pid) == identity:
                        os.kill(pid, signal.SIGTERM)
            elif transport:
                subprocess.run([*local_pty, "close", *slot_args], env=env, timeout=12)
            if agent_pid and agent_identity and process_record(agent_pid) == agent_identity:
                os.kill(agent_pid, signal.SIGTERM)
