#!/usr/bin/env python3
"""Team hooks (DESIGN.md section 4, unit 4) on the built CLI and both wrappers.

Red tests of the unit, CPU only (process launches and string work, nothing for a GPU):
- parity: the CLI's `hooks claude inject-settings` bytes equal the Claude wrapper's
  copy in and out of team panes, both carry the three team hook entries, and a team
  pane (seat or lead) starts with Claude's prompt suggestion off (build-4b);
- a pane in no team gets `{}` (nothing at PreCompact) within 50 ms p95 over 200 runs
  of the exact settings command, through /bin/sh as Claude runs it;
- in a team pane the CLI gives the lead its plan line, its plan and board after
  compaction, the keep-line, and a helper its protocol;
- both wrappers attach `cmux team mcp` only when the app exports CMUX_TEAM_MCP, never
  past --strict-mcp-config or (Claude) the managed sideload policy.

Run: CMUX_CLI_BIN=<built cmux> python3 -B tests/test_vmux_team_hooks.py
VMUX_HOOK_TEST_TREE=<tree> reads the wrappers of another tree (the red run on the base).
Cost: about 1,700 process launches (half of them the timing control) of 5 to 30 ms
each: about 15 s on a quiet machine, under 60 s on a loaded one.
"""

from __future__ import annotations

import os
import sys
import json
import time
import tempfile
import subprocess

from pathlib import Path

HERE = Path(__file__).resolve().parents[1]
TREE = Path(os.environ.get("VMUX_HOOK_TEST_TREE") or HERE)
CLAUDE_WRAPPER = TREE / "Resources/bin/cmux-claude-wrapper"
CODEX_WRAPPER = TREE / "Resources/bin/cmux-codex-wrapper"
LEAD = "AAAAAAAA-0000-4000-8000-000000000001"
HELPER = "BBBBBBBB-0000-4000-8000-000000000002"
STRANGER = "CCCCCCCC-0000-4000-8000-000000000003"
DIRECT = '"${CMUX_CLAUDE_HOOK_CMUX_BIN:-cmux}" team hook'
TEAM_HOOKS = {
    "SessionStart": f"{DIRECT} context 2>/dev/null || echo '{{}}'",
    "UserPromptSubmit": f"{DIRECT} prompt 2>/dev/null || echo '{{}}'",
    "PreCompact": f"{DIRECT} keep 2>/dev/null || true",
}
RUNS = 200
BUDGET_MS = 50.0
PLAN_LINE = "VMUX TEAM plan: Ship unit 4 (step 2/3: write the hooks); needs you: 1"
START = b'{"hook_event_name":"SessionStart","source":"startup"}'
COMPACT = b'{"hook_event_name":"SessionStart","source":"compact"}'
CLAUDE_ATTACH = [
    "cmux_claude_json_flag_true",
    "cmux_claude_json_has_key",
    "cmux_claude_sideload_flags_disabled",
    "cmux_claude_sideload_flags_disabled_uncached",
    "cmux_computer_use_json_escape",
    "cmux_team_pane",
    "cmux_team_mcp_wanted",
    "cmux_claude_team_mcp_config",
]
CODEX_ATTACH = [
    "cmux_computer_use_json_escape",
    "cmux_team_pane",
    "cmux_team_mcp_wanted",
    "cmux_codex_read_team_mcp_args",
]


def wrapper_functions(path: Path, names: list[str]) -> str:
    """Return the text of shell functions `names` of a wrapper, each to its `}` line.

    A function the wrapper lacks is left out: calling it then fails as a check would.
    """
    lines = path.read_text(encoding="utf-8").splitlines()
    chunks: list[str] = []
    for name in names:
        if f"{name}() {{" not in lines:
            continue
        start = lines.index(f"{name}() {{")
        end = lines.index("}", start)
        chunks.append("\n".join(lines[start : end + 1]))
    return "\n".join(chunks) + "\n"


def run(argv: list[str], env: dict[str, str], stdin: bytes = b"") -> str:
    """Run a command with exactly `env` and return its stdout as text."""
    done = subprocess.run(argv, env=env, input=stdin, capture_output=True, check=False)
    return done.stdout.decode("utf-8")


def base_env(home: Path) -> dict[str, str]:
    """Return an environment with no pane, team or user state: a scratch HOME only."""
    return {"HOME": str(home), "PATH": "/usr/bin:/bin", "LC_ALL": "C"}


def team_entry_failures(label: str, document: str) -> list[str]:
    """Check a settings document has each team hook once, synchronous, timeout 5."""
    groups: dict[str, list[dict[str, list[dict[str, object]]]]]
    groups = json.loads(document)["hooks"]
    failures: list[str] = []
    for event, command in TEAM_HOOKS.items():
        entries = [e for group in groups.get(event, []) for e in group["hooks"]]
        ours = [entry for entry in entries if entry["command"] == command]
        if len(ours) != 1 or ours[0].get("async") or ours[0]["timeout"] != 5:
            failures.append(f"{label}: {event} lacks one synchronous {command!r}")
    return failures


def settings_cases(root: Path) -> list[tuple[str, dict[str, str], bool]]:
    """Return (label, environment additions, team pane?) cases of the settings.

    A team pane (a seat, or the lead found by its `by-pane` record) starts with
    Claude's prompt suggestion off (build-4b): its grey predicted prompt reads as a
    draft and held the lead's wakes. Counter-examples: no team, a pane of no team, a
    lower-case seat.
    """
    store = {"VMUX_TEAMS_DIR": str(root)}
    gated = {"TEAM_SEAT": "TEAM-CMD", "CMUX_TEAM_IDLE_GATE": "1"}
    return [
        ("plain", {}, False),
        ("idle-gated seat", gated, True),
        ("seat", {"TEAM_SEAT": "HELPER-1"}, True),
        ("lower-case seat", {"TEAM_SEAT": "helper-1"}, False),
        ("lead by its record", store | {"CMUX_STABLE_SURFACE_ID": LEAD.lower()}, True),
        ("pane of no team", store | {"CMUX_STABLE_SURFACE_ID": STRANGER}, False),
    ]


def parity_failures(cli: str, home: Path, root: Path) -> list[str]:
    """Check the CLI document equals the wrapper's copy, for team panes and others."""
    failures: list[str] = []
    names = ["cmux_team_pane", "cmux_claude_build_standard_hook_settings"]
    script = wrapper_functions(CLAUDE_WRAPPER, names)
    script += "cmux_claude_build_standard_hook_settings\n"
    script += 'printf %s "$cmux_claude_standard_hook_settings_value"\n'
    for label, extra, team in settings_cases(root):
        env = base_env(home) | {"CMUX_CLI_SENTRY_DISABLED": "1"} | extra
        printed = run([cli, "hooks", "claude", "inject-settings"], env)
        copied = run(["/bin/bash", "-c", script], env)
        if printed != copied or not printed:
            failures.append(f"{label}: CLI {len(printed)} bytes, wrapper {len(copied)}")
            continue
        failures += team_entry_failures(label, printed)
        document: dict[str, object] = json.loads(printed)
        want = {"promptSuggestionEnabled": False} if team else {}
        got = {k: v for k, v in document.items() if k == "promptSuggestionEnabled"}
        if got != want:
            failures.append(f"{label}: prompt suggestion {got}, want {want}")
    return failures


def timed(command: str, env: dict[str, str], stdin: bytes) -> tuple[float, str]:
    """Run one hook command through /bin/sh; return its time in ms and its stdout."""
    started = time.perf_counter()
    out = run(["/bin/sh", "-c", command], env, stdin)
    return (time.perf_counter() - started) * 1000, out


def paired(command: str, env: dict[str, str], stdin: bytes) -> list[tuple[float, str]]:
    """Run a hook command 200 times, each after `/bin/sh -c true` (the control).

    Returns (control ms, hook ms, hook stdout) per run. The control is what the
    machine charges for any process launch at that moment: under load (another
    seat's build) it grows as much as the hook does, and the report shows both.
    """
    pairs: list[tuple[float, str]] = []
    for _ in range(RUNS):
        control, _ = timed("/usr/bin/true", env, b"")
        took, out = timed(command, env, stdin)
        pairs.extend([(control, ""), (took, out)])
    return pairs


def p95(samples: list[float]) -> float:
    """Return the 95th percentile (nearest rank) of samples."""
    ordered = sorted(samples)
    return ordered[max(0, -(-len(ordered) * 95 // 100) - 1)]


def measure(label: str, pairs: list[tuple[float, str]], report: list[str]) -> list[str]:
    """Record a hook's timing beside its control; fail when its p95 is over budget."""
    hook, control = [ms for ms, _ in pairs[1::2]], [ms for ms, _ in pairs[::2]]
    slow, median = p95(hook), sorted(hook)[len(hook) // 2]
    line = f"{label}: median {median:.1f} ms, p95 {slow:.1f} ms"
    report.append(f"{line} (control sh -c true: p95 {p95(control):.1f} ms)")
    return [f"{label}: p95 {slow:.1f} ms > {BUDGET_MS} ms"] if slow > BUDGET_MS else []


def speed_failures(env: dict[str, str], report: list[str]) -> list[str]:
    """Run each team hook 200 times in a pane of no team: `{}` within 50 ms p95."""
    failures: list[str] = []
    for event, command in TEAM_HOOKS.items():
        want = "" if event == "PreCompact" else "{}\n"
        pairs = paired(command, env, START)
        outputs = {out for _, out in pairs[1::2]}
        if outputs != {want}:
            failures.append(f"no team, {event}: outputs {sorted(outputs)[:3]}")
        failures += measure(f"no team, {event}", pairs, report)
    return failures


def write_team(root: Path) -> Path:
    """Write a store team's logs, plan and pane records (fsck then adds the snapshot).

    Lead LEAD, helper HELPER-1 (automatic unit helper-1, staged), a 3-step plan.
    """
    folder = root / LEAD
    (folder / "seats/HELPER-1").mkdir(parents=True)
    steps = ["[x] read the design", "[ ] write the hooks", "[ ] live check"]
    plan = "# Ship unit 4\n" + "".join(f"- {step}\n" for step in steps)
    (folder / "plan.md").write_text(plan, encoding="utf-8")
    stamp = "2026-12-06T19:00:00Z"
    lead = [stamp, "LEAD", "lead", "W1", "S1", "-", LEAD, "lead", "-", "-", "-", "-"]
    helper = [stamp, "HELPER-1", "open", "W1", "S2", "s:2", HELPER, "-", "opus", "-"]
    rows = [[*lead, "claude", "-"], [*helper, "-", "LEAD", "claude", "helper-1"]]
    seats = "".join("\t".join(row) + "\n" for row in rows)
    (folder / "seats.tsv").write_text(seats, encoding="utf-8")
    spec = "builder=HELPER-1 checkers=LEAD lander=- Build the hook texts"
    ledger = [
        [stamp, "helper-1", "LEAD", "spec", "-", "-", spec],
        [stamp, "helper-1", "HELPER-1", "staged", "abcdef0123456", "r.md", "-"],
    ]
    text = "".join("\t".join(row) + "\n" for row in ledger)
    (folder / "ledger.tsv").write_text(text, encoding="utf-8")
    (root / "by-pane").mkdir()
    for pane, seat, parent in ((LEAD, "LEAD", "-"), (HELPER, "HELPER-1", "LEAD")):
        record = f"{LEAD}\t{folder}\t{seat}\t{parent}\n"
        (root / "by-pane" / pane).write_text(record, encoding="utf-8")
    return folder


def hook_text(answer: str) -> str:
    """Return the model-visible text of a hook's JSON answer, empty for `{}`."""
    value: dict[str, dict[str, str]] = json.loads(answer)
    return value.get("hookSpecificOutput", {}).get("additionalContext", "")


def team_failures(env: dict[str, str], report: list[str]) -> list[str]:
    """Check the CLI's answers in a team's panes, and time the lead's prompt hook."""
    failures: list[str] = []
    lead = env | {"CMUX_STABLE_SURFACE_ID": LEAD}
    helper = env | {"CMUX_STABLE_SURFACE_ID": HELPER}
    pairs = paired(TEAM_HOOKS["UserPromptSubmit"], lead, b"{}")
    failures += measure("lead, UserPromptSubmit", pairs, report)
    lines = {hook_text(out) for _, out in pairs[1::2]}
    if lines != {PLAN_LINE}:
        failures.append(f"lead prompt: {sorted(lines)[:2]}")
    context = hook_text(timed(TEAM_HOOKS["SessionStart"], lead, COMPACT)[1])
    want = "VMUX TEAM: your context was replaced. You lead this team."
    if not context.startswith(want) or "NEEDS YOU NOW (1)" not in context:
        failures.append(f"lead context after compaction: {context[:200]!r}")
    protocol = hook_text(timed(TEAM_HOOKS["SessionStart"], helper, COMPACT)[1])
    want = "VMUX TEAM: you are helper HELPER-1. You report to LEAD."
    if not protocol.startswith(want):
        failures.append(f"helper context: {protocol[:200]!r}")
    keep = timed(TEAM_HOOKS["PreCompact"], lead, b"{}")[1]
    want = "Keep: I lead a Vmux team; plan in "
    if not keep.startswith(want) or "helper-1" not in keep:
        failures.append(f"lead keep-line: {keep[:200]!r}")
    if hook_text(timed(TEAM_HOOKS["UserPromptSubmit"], helper, b"{}")[1]):
        failures.append("a helper's prompt got a plan line")
    return failures


def claude_attach(env: dict[str, str], args: tuple[str, ...]) -> str:
    """Return the Claude wrapper's team --mcp-config JSON for a launch, or nothing."""
    script = wrapper_functions(CLAUDE_WRAPPER, CLAUDE_ATTACH)
    script += 'cmux_claude_team_mcp_config "$@" &&\n'
    script += 'printf %s "$CMUX_TEAM_MCP_CONFIG"\n'
    return run(["/bin/bash", "-c", script, "attach", *args], env)


def codex_attach(env: dict[str, str], args: tuple[str, ...]) -> list[str]:
    """Return the Codex wrapper's team `-c` overrides for a launch, empty if none."""
    script = wrapper_functions(CODEX_WRAPPER, CODEX_ATTACH)
    script += 'cmux_codex_read_team_mcp_args "$@"\n'
    script += 'for a in "${cmux_codex_team_mcp_args[@]}"; do\n'
    script += '  printf "%s\\n" "$a"\ndone\n'
    return run(["/bin/bash", "-c", script, "attach", *args], env).splitlines()


Case = tuple[str, dict[str, str], tuple[str, ...], bool]


def attach_cases(cli: str, root: Path) -> list[Case]:
    """Return (label, environment additions, argv, attached?) cases of the rule."""
    managed = root / "managed.json"
    managed.write_text('{"disableSideloadFlags": true}', encoding="utf-8")
    base = {"CMUX_CLAUDE_HOOK_CMUX_BIN": cli, "CMUX_CODEX_HOOK_CMUX_BIN": cli}
    base |= {"VMUX_TEAMS_DIR": str(root), "CMUX_STABLE_SURFACE_ID": STRANGER}
    every, team = base | {"CMUX_TEAM_MCP": "all"}, base | {"CMUX_TEAM_MCP": "team"}
    seat = team | {"TEAM_SEAT": "HELPER-2", "VMUX_TEAM_FOLDER": "/x"}
    policy = every | {"CMUX_CLAUDE_MANAGED_SETTINGS_FILE": str(managed)}
    lead = team | {"CMUX_STABLE_SURFACE_ID": LEAD.lower()}
    return [
        ("unset (an app without the setting)", base, (), False),
        ("all", every, ("hi",), True),
        ("off", base | {"CMUX_TEAM_MCP": "off"}, (), False),
        ("all, --strict-mcp-config", every, ("--strict-mcp-config", "hi"), False),
        ("team, no team", team, (), False),
        ("team, lead's record", lead, (), True),
        ("team, launched seat", seat, (), True),
        ("all, managed sideload policy", policy, (), False),
    ]


def attach_failures(cli: str, home: Path, root: Path) -> list[str]:
    """Check both wrappers attach the team server exactly when the rule says."""
    failures: list[str] = []
    server = {"vmux_team": {"command": cli, "args": ["team", "mcp"]}}
    claude_want = json.dumps({"mcpServers": server}, separators=(",", ":"))
    command = f'mcp_servers.vmux_team.command="{cli}"'
    codex_want = ["-c", command, "-c", 'mcp_servers.vmux_team.args=["team","mcp"]']
    # Unit 8: team_wait outlives Codex's default tool cut, so the server gets 660 s.
    codex_want += ["-c", "mcp_servers.vmux_team.tool_timeout_sec=660"]
    quiet = {
        "CMUX_CLAUDE_SKIP_DEFAULTS": "1",
        "CMUX_CLAUDE_MANAGED_SETTINGS_FILE": str(home / "none.json"),
        "CMUX_CLAUDE_MANAGED_SETTINGS_DIR": str(home / "none.d"),
        "CMUX_CLAUDE_REMOTE_SETTINGS_FILE": str(home / "remote.json"),
    }
    for label, extra, args, attached in attach_cases(cli, root):
        env = base_env(home) | quiet | extra
        got = claude_attach(env, args)
        if got != (claude_want if attached else ""):
            failures.append(f"claude {label}: {got!r}")
        codex = codex_attach(env, args)
        codex_attached = attached or "managed" in label
        if codex != (codex_want if codex_attached else []):
            failures.append(f"codex {label}: {codex!r}")
    return failures


def main() -> int:
    """Run every check; print one line per measure and per failure."""
    cli = os.environ.get("CMUX_CLI_BIN", "")
    if not (cli and os.access(cli, os.X_OK)):
        sys.stdout.write("FAIL: set CMUX_CLI_BIN to the built cmux CLI\n")
        return 1
    report = [f"load average {os.getloadavg()[0]:.1f} at the start"]
    with tempfile.TemporaryDirectory(prefix="vmux-team-hooks-") as scratch:
        home, root = Path(scratch, "home"), Path(scratch, "teams")
        empty = Path(scratch, "none")
        for folder in (home, root, empty):
            folder.mkdir()
        folder = write_team(root)
        hook_env = base_env(home) | {"CMUX_CLAUDE_HOOK_CMUX_BIN": cli}
        # The snapshot a real store keeps (unit 1 writes it at each append): the budget
        # is "50 ms p95 from snapshot.json"; without it each hook replays both logs.
        fsck = [cli, "team", "fsck", "--folder", str(folder)]
        run(fsck, hook_env | {"VMUX_TEAMS_DIR": str(root)})
        no_team = {"VMUX_TEAMS_DIR": str(empty), "CMUX_STABLE_SURFACE_ID": STRANGER}
        failures = parity_failures(cli, home, root)
        failures += speed_failures(hook_env | no_team, report)
        failures += team_failures(hook_env | {"VMUX_TEAMS_DIR": str(root)}, report)
        failures += attach_failures(cli, home, root)
    for line in report:
        sys.stdout.write(f"MEASURE {line}\n")
    for failure in failures:
        sys.stdout.write(f"FAIL {failure}\n")
    verdict = f"{len(failures)} failures" if failures else "PASS team hooks"
    sys.stdout.write(verdict + "\n")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
