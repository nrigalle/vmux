"""Bounded-memory check of `cmux claude-account watch` over many scans.

The launchd account watcher runs `watch --period 10` for days. On 7 Dec 2026 it grew
about 7 GB an hour: each scan reads every live session's transcript tail (1 MiB) and
the loop never returned, so what each scan autoreleased was never freed.

The watcher runs against a scratch store only (no app, no socket, account probes on
`/usr/bin/false`): a pool of two slot folders and SESSIONS hook records whose
transcripts hold TRANSCRIPT_BYTES of fake Claude turns, all owned by a `sleep` child so
they read as live. The watcher's lifetime peak footprint (proc_pid_rusage, no
subprocess) is read after a warm-up, then every two scans; the test fails when it grew
by more than LIMIT_PER_SCAN for each scan of the window. The peak, not the current
footprint: a healthy pass allocates its tails then frees them, so the current value
swings by one pass (60 to 84 MiB measured), while the peak only rises when memory is
kept. The warm-up lets a healthy peak settle (measured: flat after about 16 s; one
later step of 16 MiB seen on a Release build, then flat).

The limit is half of what the fake sessions alone leak a scan when the pass is not
drained (SESSIONS tails of 1 MiB), whatever else the machine runs. Adoption reads the
machine's process table: a Claude process of a Vmux pane without hooks is recorded in
the scratch hook store only and its transcript only read; it adds to a leak, never
hides one.

Cost: CPU only, at most RUN_SECONDS of wall time (period floor 2 s); a leak stops the
run as soon as it is over the window's budget, so a red run stays short. The fixture
writes SESSIONS * TRANSCRIPT_BYTES to a temp folder, removed after.

Usage: CMUX_CLI_BIN=<built cmux> python3 tests/test_claude_account_watch_memory.py
"""

from __future__ import annotations

import os
import sys
import json
import time
import uuid
import ctypes
import shutil
import signal
import tempfile
import subprocess

from pathlib import Path

SESSIONS = 6
RUN_SECONDS = 56
PERIOD_SECONDS = 2
WARMUP_SECONDS = 16
TRANSCRIPT_BYTES = 1_200_000
# Half of SESSIONS 1 MiB tails: the base leaked 27 to 37 MiB a scan on this Mac.
LIMIT_PER_SCAN = SESSIONS * 1_048_576 // 2
WINDOW_SCANS = (RUN_SECONDS - WARMUP_SECONDS) // PERIOD_SECONDS
BUDGET = LIMIT_PER_SCAN * WINDOW_SCANS
# rusage_info_v4: uuid[16], then u64 fields; ri_phys_footprint is the 8th (index 7),
# ri_lifetime_max_phys_footprint the 29th (index 28). The buffer is v4's 296 bytes.
RUSAGE_INFO_V4 = 4
RUSAGE_V4_BYTES = 16 + 8 * 35
PHYS_FOOTPRINT_OFFSET = 16 + 8 * 7
PEAK_FOOTPRINT_OFFSET = 16 + 8 * 28
MIB = 1_048_576


def say(line: str) -> None:
    """Print one result line of the test."""
    sys.stdout.write(line + "\n")


def footprints(pid: int) -> tuple[int, int]:
    """Return the current and lifetime peak physical footprints of `pid`, bytes."""
    libproc = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)
    buffer = ctypes.create_string_buffer(RUSAGE_V4_BYTES)
    if libproc.proc_pid_rusage(pid, RUSAGE_INFO_V4, buffer) != 0:
        message = f"proc_pid_rusage({pid}) failed: errno {ctypes.get_errno()}"
        raise OSError(message)
    raw = buffer.raw
    now = raw[PHYS_FOOTPRINT_OFFSET : PHYS_FOOTPRINT_OFFSET + 8]
    peak = raw[PEAK_FOOTPRINT_OFFSET : PEAK_FOOTPRINT_OFFSET + 8]
    return int.from_bytes(now, "little"), int.from_bytes(peak, "little")


def transcript_line(index: int) -> str:
    """Return one fake main-thread transcript line: a prompt, else a reply."""
    stamp = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() - 3600))
    message: dict[str, object]
    if index % 2 == 0:
        kind = "user"
        message = {"role": "user", "content": "go on " + "x" * 200}
    else:
        kind = "assistant"
        text = {"type": "text", "text": "reply " + "y" * 600}
        message = {"role": "assistant", "model": "claude-opus-5-5", "content": [text]}
    record = {
        "type": kind,
        "message": message,
        "timestamp": stamp,
        "uuid": str(uuid.uuid4()),
        "isSidechain": False,
    }
    return json.dumps(record)


def transcript_body() -> str:
    """Return a transcript of at least TRANSCRIPT_BYTES, newline-terminated."""
    lines: list[str] = []
    size = 0
    while size < TRANSCRIPT_BYTES:
        lines.append(transcript_line(len(lines)))
        size += len(lines[-1]) + 1
    return "\n".join(lines) + "\n"


def write_fixture(root: Path, owner_pid: int) -> dict[str, str]:
    """Write the scratch stores and transcripts under `root`; return the watcher env."""
    accounts = root / "accounts"
    for slot in ("1", "2"):
        (accounts / slot).mkdir(parents=True)
    settings = {"enabled": True, "includeDefaultLogin": False}
    (accounts / "settings.json").write_text(json.dumps(settings))
    (root / "teams").mkdir()
    transcripts = root / "transcripts"
    transcripts.mkdir()
    body = transcript_body()
    now = time.time()
    sessions: dict[str, dict[str, object]] = {}
    for number in range(SESSIONS):
        session = str(uuid.uuid4())
        path = transcripts / f"{session}.jsonl"
        path.write_text(body)
        sessions[session] = {
            "sessionId": session,
            "workspaceId": str(uuid.uuid4()).upper(),
            "surfaceId": str(uuid.uuid4()).upper(),
            "cwd": str(root),
            "transcriptPath": str(path),
            "pid": owner_pid,
            "startedAt": now - 600 - number,
            "updatedAt": now - 300,
        }
    hooks = root / "claude-hook-sessions.json"
    hooks.write_text(json.dumps({"version": 1, "sessions": sessions}))
    own = ("CMUX_", "VMUX_")
    env = {key: value for key, value in os.environ.items() if not key.startswith(own)}
    env.update(
        {
            "VMUX_TEAMS_DIR": str(root / "teams"),
            "CMUX_SOCKET_PATH": str(root / "absent.sock"),
            "VMUX_CLAUDE_ACCOUNTS_DIR": str(accounts),
            "CMUX_CLAUDE_HOOK_STATE_PATH": str(hooks),
            "CMUX_AGENT_LAUNCH_EXECUTABLE": "/usr/bin/false",
        }
    )
    return env


def cli_path() -> str:
    """Return the `cmux` binary under test (CMUX_CLI_BIN)."""
    given = os.environ.get("CMUX_CLI_BIN", "")
    if not given:
        message = "set CMUX_CLI_BIN to the built cmux"
        raise SystemExit(message)
    return given


def sample_footprints(pid: int) -> tuple[list[tuple[int, int]], float]:
    """Sample (current, peak) footprints of `pid` every two scans after the warm-up.

    Stops at RUN_SECONDS, or as soon as the peak grew past BUDGET (a leak: the verdict
    is already known, and a leaking watcher should not keep eating RAM). Returns the
    samples and the seconds they span.
    """
    time.sleep(WARMUP_SECONDS)
    started = time.monotonic()
    samples = [footprints(pid)]
    deadline = started + RUN_SECONDS - WARMUP_SECONDS
    while time.monotonic() < deadline and samples[-1][1] - samples[0][1] <= BUDGET:
        time.sleep(PERIOD_SECONDS * 2)
        samples.append(footprints(pid))
    return samples, time.monotonic() - started


def verdict(samples: list[tuple[int, int]], seconds: float) -> int:
    """Print the samples and the peak's growth; return 0 when within BUDGET, else 1."""
    growth = samples[-1][1] - samples[0][1]
    scans = max(1.0, seconds / PERIOD_SECONDS)
    say("footprint MiB: " + " ".join(f"{now / MIB:.1f}" for now, _ in samples))
    say("peak MiB: " + " ".join(f"{peak / MIB:.1f}" for _, peak in samples))
    say(
        f"peak growth {growth / MIB:.1f} MiB in {seconds:.0f} s (about {scans:.0f} "
        f"scans, {growth / scans / 1024:.0f} KiB a scan); budget {BUDGET / MIB:.0f} "
        f"MiB = {LIMIT_PER_SCAN // 1024} KiB a scan for {WINDOW_SCANS} scans"
    )
    if growth > BUDGET:
        say("FAIL watcher memory grows with each scan")
        return 1
    say("PASS watcher memory bounded")
    return 0


def main() -> int:
    """Run the watcher on the fixture and check its footprint growth per scan."""
    root = Path(tempfile.mkdtemp(prefix="cmux-watch-memory-"))
    owner = subprocess.Popen(["/bin/sleep", str(RUN_SECONDS + 60)])
    watcher = None
    try:
        env = write_fixture(root, owner.pid)
        period = str(PERIOD_SECONDS)
        command = [cli_path(), "claude-account", "watch", "--period", period]
        quiet = subprocess.DEVNULL
        watcher = subprocess.Popen(
            command, env=env, stdin=quiet, stdout=quiet, stderr=quiet
        )
        samples, seconds = sample_footprints(watcher.pid)
        if watcher.poll() is not None:
            say(f"FAIL watcher exited early with {watcher.returncode}")
            return 1
        return verdict(samples, seconds)
    finally:
        for process in (watcher, owner):
            if process is not None and process.poll() is None:
                process.send_signal(signal.SIGTERM)
                _ = process.wait(timeout=10)
        shutil.rmtree(root, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
