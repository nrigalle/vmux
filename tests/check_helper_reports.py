"""Prove a helper's report, help request and exit code reach its parent only.

Usage: python3 tests/check_helper_reports.py APP

Runs a private copy of APP (see check_local_persistent_recovery.TaggedApp),
in about a minute:
1. A parent workspace and an unrelated workspace start.
2. From the parent's surface, `cmux helper launch` starts a helper in a
   persistent workspace. The helper reports, asks for help, then waits.
3. The app is killed (a crash) and relaunched while the helper waits.
4. The helper is released and exits with code 7.
The parent must hold exactly three messages on the launch's thread, sent by
the helper's surface under the helper's name: the report, the help request
and "exited with code 7". The unrelated workspace must hold none, and
`cmux helper list` must show the launch with its parent and helper.
Prints one RESULT line per verdict and exits 1 when any verdict is False.
"""

import sys
import json
import shlex
import signal
import tempfile

from pathlib import Path

import check_local_persistent_recovery as recovery

NAME = "builder-1"
REPORT = "half done"
HELP = "need the staging key"


def field(message: dict[str, object], *names: str) -> str:
    """Return the first present field of a message as text."""
    for name in names:
        if name in message:
            return str(message[name])
    return ""


def inbox(app: recovery.TaggedApp, surface: str) -> list[dict[str, object]]:
    """Return every message stored for a surface, oldest first."""
    result = app.cli(
        "--json",
        "rpc",
        "agent.message.list",
        json.dumps({"surface": surface, "limit": 50}),
    )
    if result.returncode != 0:
        return []
    messages = json.loads(result.stdout).get("messages", [])
    return list(reversed(messages)) if isinstance(messages, list) else []


def new_workspace(app: recovery.TaggedApp, name: str) -> tuple[str, str]:
    """Create a plain workspace and return its workspace and surface ids."""
    created = app.cli(
        "--json",
        "--id-format",
        "uuids",
        "workspace",
        "create",
        "--name",
        name,
        "--cwd",
        str(app.scratch),
    )
    assert created.returncode == 0, created.stderr
    reply = json.loads(created.stdout)
    return reply["workspace_id"], reply["surface_id"]


def launch_helper(
    app: recovery.TaggedApp, parent: tuple[str, str], release: Path
) -> dict[str, object]:
    """Run `cmux helper launch` as the parent's surface; return its record."""
    script = (
        'C="$CMUX_BUNDLED_CLI_PATH"; '
        f'"$C" helper report {shlex.quote(REPORT)} && '
        f'"$C" helper help {shlex.quote(HELP)} && '
        f"while [ ! -f {shlex.quote(str(release))} ]; do sleep 0.2; done; exit 7"
    )
    env = app.env | {"CMUX_WORKSPACE_ID": parent[0], "CMUX_SURFACE_ID": parent[1]}
    result = recovery.subprocess.run(
        [
            str(app.cli_path),
            "--socket",
            str(app.socket),
            "--json",
            "helper",
            "launch",
            "--name",
            NAME,
            "--",
            script,
        ],
        env=env,
        capture_output=True,
        text=True,
        timeout=20,
        check=False,
    )
    assert result.returncode == 0, result.stderr or result.stdout
    record = json.loads(result.stdout)
    assert isinstance(record, dict)
    return record


def thread_messages(
    app: recovery.TaggedApp, surface: str, launch: str
) -> list[dict[str, object]]:
    """Return the surface's messages on the launch's thread."""
    return [
        m for m in inbox(app, surface) if field(m, "thread_id", "threadId") == launch
    ]


def check_messages(
    messages: list[dict[str, object]], helper_surface: str
) -> tuple[bool, str]:
    """Check the three bodies, the sender name and the sender surface."""
    bodies = [field(m, "body") for m in messages]
    expected = (
        f"Report from helper {NAME}: {REPORT}",
        f"Help requested by helper {NAME}: {HELP}",
        f"Helper {NAME} exited with code 7.",
    )
    senders = {field(m, "sender_name", "senderName", "from") for m in messages}
    surfaces = {
        field(m, "sender_surface_id", "senderSurfaceId").lower() for m in messages
    }
    passed = (
        tuple(bodies) == expected
        and senders == {NAME}
        and surfaces == {helper_surface.lower()}
    )
    return passed, f"bodies {bodies}; senders {senders}; sender surfaces {surfaces}"


def run_reports(app: recovery.TaggedApp) -> list[bool]:
    """Drive steps 1 to 4 and return the verdicts."""
    parent = new_workspace(app, "Parent")
    unrelated = new_workspace(app, "Unrelated")
    release = app.scratch / "release-helper"
    record = launch_helper(app, parent, release)
    launch = field(record, "launch_id")
    helper_surface = field(record, "helper_surface_id")
    recovery.report(
        f"helper {launch} in surface {helper_surface} for parent {parent[1]}"
    )
    early = recovery.wait_for(lambda: len(thread_messages(app, parent[1], launch)) >= 2)
    assert early, f"report and help never arrived: {inbox(app, parent[1])}"
    assert app.gui is not None
    app.gui.send_signal(signal.SIGKILL)
    _ = app.gui.wait(timeout=10)
    app.launch()
    recovery.report("the app was killed and relaunched while the helper waited")
    release.touch()
    late = recovery.wait_for(
        lambda: len(thread_messages(app, parent[1], launch)) >= 3, limit=90
    )
    messages = thread_messages(app, parent[1], launch)
    passed, detail = check_messages(messages, helper_surface)
    results = [recovery.verdict("parent", passed=bool(late) and passed, detail=detail)]
    stray = inbox(app, unrelated[1])
    results.append(
        recovery.verdict("unrelated", passed=not stray, detail=f"{len(stray)} messages")
    )
    listed = app.cli("--json", "helper", "list")
    known = (
        listed.returncode == 0
        and launch in listed.stdout
        and parent[1] in listed.stdout
    )
    results.append(
        recovery.verdict("record", passed=known, detail=listed.stdout[-400:])
    )
    return results


def main() -> int:
    """Run the helper report checks once on a private copy of APP."""
    source = Path(sys.argv[1]).resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="vmux-rep-", dir="/private/tmp") as folder:
        scratch = Path(folder)
        app = recovery.TaggedApp(source, scratch)
        app.prepare(None, recovery.make_mock_claude(scratch, "unused"))
        results: list[bool] = []
        try:
            app.launch()
            results = run_reports(app)
        finally:
            recovery.clean_up(app)
    return 0 if results and all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
