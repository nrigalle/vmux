"""Exercise the local daemon with a synthetic PTY and two successive attachments."""

import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import time

daemon = Path(sys.argv[1]).resolve(strict=True)


def wait_for(predicate, timeout=15):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(0.05)
    raise RuntimeError("The local PTY did not produce the expected evidence")


def identity(pid):
    result = subprocess.run(["/bin/ps", "-p", str(pid), "-o", "state=,lstart=,command="],
                            capture_output=True, text=True, timeout=5)
    parts = result.stdout.strip().split(maxsplit=6)
    if result.returncode or len(parts) != 7 or "Z" in parts[0]:
        return None
    return tuple(parts[1:])


with tempfile.TemporaryDirectory(prefix="vmux-local-pty-", dir="/private/tmp") as directory:
    scratch = Path(directory)
    flags = ["--state-dir", str(scratch / "state"), "--slot", "fixture-pane"]
    marker = scratch / "agent.pid"
    script = scratch / "synthetic-agent.sh"
    script.write_text(
        "#!/bin/sh\n" + f"printf '%s\\n' \"$$\" > {shlex.quote(str(marker))}\n"
        + "printf 'READY\\n'\nwhile IFS= read -r line; do printf 'REPLY:%s\\n' \"$line\"; done\n"
    )
    environment = {key: value for key, value in os.environ.items()
                   if not key.startswith(("CMUX_", "VMUX_", "GH_", "GITHUB_", "ANTHROPIC_", "OPENAI_"))}
    environment["CMUX_REMOTE_DAEMON_SOCKET_DIR"] = str(scratch)
    clients = []

    def attach(label, *options):
        output = scratch / f"{label}.log"
        with output.open("wb") as stream:
            process = subprocess.Popen([daemon, "local-pty", "attach", *flags, *options],
                                       cwd=scratch, env=environment, stdin=subprocess.PIPE, stdout=stream, stderr=stream)
        clients.append(process)
        return process, output

    def target_reply(process, output, token):
        process.stdin.write(f"{token}\n".encode())
        process.stdin.flush()
        wait_for(lambda: f"REPLY:{token}".encode() in output.read_bytes())

    def close(close_flags=None):
        return subprocess.run([daemon, "local-pty", "close", *(close_flags or flags)], cwd=scratch, env=environment,
                              capture_output=True, text=True, timeout=15)

    try:
        first, output = attach("first", "--command", f"exec /bin/sh {shlex.quote(str(script))}")
        wait_for(lambda: b"READY" in output.read_bytes() and marker.is_file())
        agent = int(marker.read_text())
        original = identity(agent)
        assert original and str(script) in original[-1]
        target_reply(first, output, "before-detach")
        first.kill()
        first.wait(timeout=5)
        assert identity(agent) == original, "the first attachment owned the terminal process"

        second, replay = attach("reattached", "--existing")
        wait_for(lambda: b"REPLY:before-detach" in replay.read_bytes())
        target_reply(second, replay, "after-reattach")
        assert identity(agent) == original
        print(f"One terminal process ({agent}) accepted input before and after the attachment crash.", flush=True)

        result = close()
        assert result.returncode == 0, result.stderr
        wait_for(lambda: identity(agent) is None)
        second.wait(timeout=5)
        missing, output = attach("missing", "--existing")
        assert missing.wait(timeout=8) != 0, output.read_text()
        late, output = attach("late-initial-attach", "--command", f"exec /bin/sh {shlex.quote(str(script))}")
        assert late.wait(timeout=8) != 0, output.read_text()
        assert "local terminal was closed" in output.read_text()
        cold = subprocess.run([daemon, "local-pty", "close", "--state-dir", str(scratch / "state"),
                               "--slot", "never-started"], env=environment, capture_output=True,
                              text=True, timeout=15)
        assert cold.returncode == 0, cold.stderr
        race = subprocess.run([daemon, "local-pty", "attach", "--state-dir", str(scratch / "state"),
                               "--slot", "never-started", "--command", "exit 97"], env=environment,
                              input="", capture_output=True, text=True, timeout=15)
        assert race.returncode == 1 and "local terminal was closed" in race.stderr, race.stderr
        print("Close reaped the agent and barred a later start, even for an unopened slot.", flush=True)

        flags[-1] = "detached-fixture"
        detached, output = attach("detach-before-close", "--command", f"exec /bin/sh {shlex.quote(str(script))}")
        wait_for(lambda: b"READY" in output.read_bytes())
        detached_agent = int(marker.read_text())
        detached_identity = identity(detached_agent)
        assert detached_identity
        detached.kill()
        detached.wait(timeout=5)
        assert identity(detached_agent) == detached_identity
        alias_flags = flags.copy()
        alias_flags[1] = str(Path("/tmp") / scratch.name / "state")
        result = close(alias_flags)
        assert result.returncode == 0, result.stderr
        wait_for(lambda: identity(detached_agent) is None)
        print("Close reaped the detached agent through the /tmp alias of /private/tmp.", flush=True)
    except Exception:
        for log in scratch.glob("*.log"):
            print(log.name, log.read_text(errors="replace"), flush=True)
        raise
    finally:
        for client in clients:
            if client.poll() is None:
                client.terminate()
                client.wait(timeout=5)
        close()
