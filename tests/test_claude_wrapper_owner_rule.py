#!/usr/bin/env python3
"""Check the wrapper's side of the owner's account rule (6 Dec 2026) with a stub CLI.

A launch hands its `--model` to `cmux claude-account pick`; when the pick answers a
second line `model=<id>` (no account has Fable left), the launch runs that model: its
`--model` value is replaced, or `--model <id>` is put first. Prompt text after `--` is
never touched. The CLI is a stub that records its argv and prints a fixed answer, so no
build is needed. Run: python3 <this file>. CMUX_ACCOUNT_SWITCH_WRAPPER checks another
wrapper copy (the negative control: the wrapper before the rule fails every case).
"""

from __future__ import annotations

import os
import sys
import tempfile

from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
os.environ.setdefault("CMUX_ACCOUNT_SWITCH_CLI", "/usr/bin/false")

from test_claude_wrapper_account_switch import (
    SLOT_VAR,
    Checks,
    FakeAppSocket,
    base_env,
    read_env,
    read_text,
    run_wrapper,
    build_harness,
    make_executable,
)

OPUS = "claude-opus-5-5"
Case = tuple[list[str], str, str, list[str]]
FABLE = "claude-fable-5-2"

# Stub CLI: records the pick's argv, answers slot 1, and STUB_MODEL_LINE if set.
STUB_CLI = """#!/usr/bin/env bash
if [[ "${1:-}" == "claude-account" && "${2:-}" == "pick" ]]; then
  printf '%s\\n' "$@" > "$STUB_PICK_ARGS"
  printf '%s\\n' "$STUB_SLOT"
  [[ -n "${STUB_MODEL_LINE:-}" ]] && printf '%s\\n' "$STUB_MODEL_LINE"
fi
exit 0
"""

# (launch argv, model line the pick prints, model the pick must see, argv Claude gets
# after the wrapper's own flags).
CASES: list[Case] = [
    (["--model", FABLE, "hi"], f"model={OPUS}", FABLE, ["--model", OPUS, "hi"]),
    ([f"--model={FABLE}", "hi"], f"model={OPUS}", FABLE, [f"--model={OPUS}", "hi"]),
    (
        ["-m", FABLE, "--", "--model", "x"],
        f"model={OPUS}",
        FABLE,
        ["-m", OPUS, "--", "--model", "x"],
    ),
    (["hi"], f"model={OPUS}", "", ["--model", OPUS, "hi"]),
    (["--model", FABLE, "hi"], "", FABLE, ["--model", FABLE, "hi"]),
]


def tail(args: list[str], length: int) -> list[str]:
    """Return the last `length` arguments Claude received (the launch's own)."""
    return args[-length:] if length else []


def run_case(checks: Checks, index: int, case: Case) -> None:
    """Launch once through the wrapper with the stub's answer and check both ends."""
    argv, model_line, asked, wanted = case
    with tempfile.TemporaryDirectory(prefix="vmux-owner-rule-") as directory:
        harness = build_harness(Path(directory))
        stub = harness.tmp / "stub-cli"
        make_executable(stub, STUB_CLI)
        app = FakeAppSocket(path=harness.tmp / "app.sock")
        app.start()
        env = {
            **base_env(harness, app.path),
            "REAL_CMUX_CLI": str(stub),
            "STUB_PICK_ARGS": str(harness.tmp / "pick-args.log"),
            "STUB_SLOT": str(harness.accounts / "1"),
            "STUB_MODEL_LINE": model_line,
        }
        run_wrapper(harness, env, argv)
        app.stop()
        pick = read_text(harness.tmp / "pick-args.log").splitlines()
        seen = pick[pick.index("--model") + 1] if "--model" in pick else ""
        checks.expect(seen == asked, f"case {index}: pick saw {seen!r}, want {asked!r}")
        args = read_text(harness.args_log).splitlines()
        got = tail(args, len(wanted))
        checks.expect(got == wanted, f"case {index}: claude got {got}, want {wanted}")
        slot = read_env(harness.env_log).get(SLOT_VAR)
        checks.expect(slot == str(harness.accounts / "1"), f"case {index}: slot {slot}")


def main() -> int:
    """Run every case, print each failure, and return 1 on any."""
    checks = Checks()
    for index, case in enumerate(CASES):
        run_case(checks, index, case)
    for failure in checks.failures:
        sys.stderr.write(f"FAIL {failure}\n")
    sys.stdout.write(f"{len(CASES)} cases, {len(checks.failures)} failures\n")
    return 1 if checks.failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
