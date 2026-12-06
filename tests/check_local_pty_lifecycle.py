"""Check the local PTY daemon's lifecycle verbs with a real daemon binary.

Usage: python3 tests/check_local_pty_lifecycle.py DAEMON

Proves, without a GUI, in about 5 s:
1. attach exits with the session command's own exit code (7; 128+15 for TERM).
2. status says live while a daemon runs the slot, gone once the daemon and
   its agent are killed (the model of a Mac restart), closed after close.
3. A gone slot starts again on the same slot (what restore does after a
   restart) and its new agent accepts input.
4. sweep ends an unowned slot (daemon and agent reaped, folder removed) and
   leaves an owned one running.
Prints one line per proved fact; exits non-zero on the first failure.
"""

import os
import sys
import time
import shlex
import signal
import tempfile
import subprocess

from pathlib import Path
from collections.abc import Callable

READY = b"READY"


def report(line: str) -> None:
    """Write one proved fact to stdout at once."""
    _ = sys.stdout.write(line + "\n")
    sys.stdout.flush()


def wait_for(predicate: Callable[[], object], timeout: float = 15) -> object:
    """Poll predicate every 50 ms until it is truthy; raise after timeout s."""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(0.05)
    message = "the local PTY did not reach the expected state"
    raise RuntimeError(message)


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


def daemon_pid(daemon: Path, slot: str) -> int | None:
    """Return the PID of the daemon serving slot, from the process list."""
    listing = subprocess.run(
        ["/bin/ps", "-ax", "-o", "pid=,command="],
        capture_output=True,
        text=True,
        timeout=5,
        check=True,
    ).stdout
    wanted = f"{daemon} serve --persistent-server --slot {slot}"
    for line in listing.splitlines():
        pid, _, command = line.strip().partition(" ")
        if command.strip() == wanted:
            return int(pid)
    return None


class Fixture:
    """One private state folder, its environment and the daemon binary."""

    def __init__(self, daemon: Path, scratch: Path) -> None:
        self.daemon: Path = daemon
        self.scratch: Path = scratch
        self.state: Path = scratch / "state"
        self.env: dict[str, str] = {
            key: value
            for key, value in os.environ.items()
            if not key.startswith(("CMUX_", "VMUX_", "GH_", "GITHUB_", "ANTHROPIC_"))
        } | {"CMUX_REMOTE_DAEMON_SOCKET_DIR": str(scratch)}
        self.clients: list[subprocess.Popen[bytes]] = []

    def run(self, verb: str, *args: str) -> subprocess.CompletedProcess[str]:
        """Run one local-pty verb to completion with empty input."""
        state = ("--state-dir", str(self.state))
        return subprocess.run(
            [str(self.daemon), "local-pty", verb, *state, *args],
            env=self.env,
            input="",
            capture_output=True,
            text=True,
            timeout=20,
            check=False,
        )

    def attach(self, slot: str, command: str) -> tuple[subprocess.Popen[bytes], Path]:
        """Start an attachment that keeps its input open; return it and its log."""
        log = self.scratch / f"{slot}-{len(self.clients)}.log"
        with log.open("wb") as stream:
            client = subprocess.Popen(
                [
                    str(self.daemon),
                    "local-pty",
                    "attach",
                    "--state-dir",
                    str(self.state),
                    "--slot",
                    slot,
                    "--command",
                    command,
                ],
                env=self.env,
                stdin=subprocess.PIPE,
                stdout=stream,
                stderr=stream,
            )
        self.clients.append(client)
        return client, log

    def agent(self, slot: str) -> tuple[int, tuple[str, ...], subprocess.Popen[bytes]]:
        """Start an agent that prints its PID and echoes input; wait until ready."""
        marker = self.scratch / f"{slot}.pid"
        marker.unlink(missing_ok=True)
        script = (
            f"printf '%s\\n' \"$$\" > {shlex.quote(str(marker))}; printf 'READY\\n'; "
            "while IFS= read -r line; do printf 'REPLY:%s\\n' \"$line\"; done"
        )
        client, log = self.attach(slot, script)
        _ = wait_for(lambda: READY in log.read_bytes() and marker.is_file())
        pid = int(marker.read_text().strip())
        record = identity(pid)
        assert record, f"agent {pid} is not running"
        token = f"token-{slot}".encode()
        assert client.stdin is not None
        _ = client.stdin.write(token + b"\n")
        client.stdin.flush()
        _ = wait_for(lambda: b"REPLY:" + token in log.read_bytes())
        return pid, record, client

    def status(self, slot: str) -> str:
        """Return the slot state the daemon reports."""
        result = self.run("status", "--slot", slot)
        assert result.returncode == 0, result.stderr
        return result.stdout.strip()


def check_exit_codes(fixture: Fixture) -> None:
    """Check that attach returns the command's exit status, 128+N for a signal.

    The attachment's input stays open, as a terminal's does: at end of input
    an attachment detaches and leaves the command running.
    """
    for slot, command, expected in (
        ("exit-seven", "sleep 0.2; exit 7", 7),
        ("killed", "kill -TERM $$", 128 + signal.SIGTERM),
        ("clean", "true", 0),
    ):
        client, _ = fixture.attach(slot, command)
        assert client.wait(timeout=10) == expected, (command, client.returncode)
    report("attach exited 7, 143 and 0 with its command.")


def check_restart_after_daemon_loss(fixture: Fixture) -> None:
    """Check that a killed daemon reads as gone, then its slot starts again."""
    slot = "restart"
    pid, record, client = fixture.agent(slot)
    daemon = wait_for(lambda: daemon_pid(fixture.daemon, slot))
    assert isinstance(daemon, int)
    assert fixture.status(slot) == "live"
    client.kill()
    _ = client.wait(timeout=5)
    assert identity(pid) == record, "the agent ended with its attachment"
    os.kill(daemon, signal.SIGKILL)
    os.kill(pid, signal.SIGKILL)
    _ = wait_for(lambda: identity(pid) is None and identity(daemon) is None)
    assert fixture.status(slot) == "gone"
    existing = fixture.run("attach", "--slot", slot, "--existing")
    assert existing.returncode != 0, "a gone slot reattached"
    new_pid, _, _ = fixture.agent(slot)
    assert new_pid != pid
    assert fixture.status(slot) == "live"
    report("A killed daemon read as gone; the same slot started a new agent.")
    closed = fixture.run("close", "--slot", slot)
    assert closed.returncode == 0, closed.stderr
    _ = wait_for(lambda: identity(new_pid) is None)
    assert fixture.status(slot) == "closed"
    report("close reaped it and status reads closed.")


def check_sweep(fixture: Fixture) -> None:
    """Check that sweep ends the unowned slot and keeps the owned one."""
    # Started in this order on purpose; each waits until its agent answers.
    orphan_pid, orphan_record, orphan = fixture.agent("orphan")
    owned_pid, owned_record, owned = fixture.agent("owned")
    for client in (orphan, owned):
        client.kill()
        _ = client.wait(timeout=5)
    orphan_daemon = daemon_pid(fixture.daemon, "orphan")
    assert orphan_daemon
    assert identity(orphan_pid) == orphan_record
    before = str(int(time.time()) + 2)
    time.sleep(2.1)
    result = fixture.run("sweep", "--keep", "owned", "--before", before)
    assert result.returncode == 0, result.stderr
    assert "orphan closed-orphan" in result.stdout.splitlines(), result.stdout
    _ = wait_for(lambda: identity(orphan_pid) is None)
    _ = wait_for(lambda: identity(orphan_daemon) is None)
    assert not (fixture.state / "local-v1/orphan").exists()
    assert identity(owned_pid) == owned_record
    assert fixture.status("owned") == "live"
    report("sweep reaped the unowned daemon and agent and kept the owned one.")
    assert fixture.run("close", "--slot", "owned").returncode == 0


def main() -> int:
    """Run every check in a private folder and clean up after it."""
    daemon = Path(sys.argv[1]).resolve(strict=True)
    scratch = tempfile.TemporaryDirectory(prefix="vmux-pty-life-", dir="/private/tmp")
    with scratch as folder:
        fixture = Fixture(daemon, Path(folder))
        try:
            check_exit_codes(fixture)
            check_restart_after_daemon_loss(fixture)
            check_sweep(fixture)
        finally:
            for client in fixture.clients:
                if client.poll() is None:
                    client.kill()
                    _ = client.wait(timeout=5)
            for slot in ("restart", "orphan", "owned"):
                _ = fixture.run("close", "--slot", slot)
    return 0


if __name__ == "__main__":
    sys.exit(main())
