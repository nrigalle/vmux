#!/usr/bin/env python3
"""The agy wrapper must never take a cmux pane's agy shim for the real agy.

Every terminal pane gets a shim folder (cmux-cli-shims/<surface>/agy) on PATH whose
agy execs this wrapper. If the wrapper's search for the real agy returns that shim,
the two exec each other forever: seen live on 6 Dec 2026, where `agy` typed in a
pane never started and one process alternated between the two scripts.
Each case runs the wrapper with a 5 s guard; a loop shows as a timeout.
Run: python3 tests/test_agy_wrapper_shim_loop.py
"""

from __future__ import annotations

import os
import sys
import json
import tempfile
import subprocess

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WRAPPER = ROOT / "Resources" / "bin" / "agy"
GUARD_S = 5
SURFACE = "2D91C1FB-5EF3-4517-B22B-32FBE86DB3C1"
OTHER_SURFACE = "ECDC130D-2F0E-4C64-93E5-655DCC114EE8"


def executable(path: Path, text: str) -> None:
    """Write an executable script, making its folder first."""
    path.parent.mkdir(parents=True, exist_ok=True)
    _ = path.write_text(text, encoding="utf-8")
    path.chmod(0o755)


def shim(folder: Path) -> Path:
    """Write a pane shim like cmux's own: it execs the wrapper with its arguments."""
    path = folder / "agy"
    executable(path, f'#!/bin/bash\nexec "{WRAPPER}" "$@"\n')
    return path


def run_case(root: Path, *, own_shim: bool) -> list[str]:
    """Run the wrapper with a pane shim first on PATH; give the real agy's argv.

    own_shim: the shim on PATH is this pane's (CMUX_AGY_WRAPPER_SHIM names it);
    otherwise it belongs to another surface, as in a split that kept its PATH.
    """
    real = root / "bin" / "agy"
    result = root / "agy-result.json"
    script = "import json,sys; json.dump(sys.argv[1:], open(sys.argv[1], 'w'))"
    executable(real, f'#!/bin/sh\nexec python3 -c "{script}" {result} "$@"\n')
    shims = root / "cmux-cli-shims"
    path = shim(shims / (SURFACE if own_shim else OTHER_SURFACE))
    environment = {
        "PATH": f"{path.parent}:{real.parent}:/usr/bin:/bin",
        "HOME": str(root / "home"),
        "CMUX_AGY_WRAPPER_SHIM": str(shims / SURFACE / "agy"),
        "CMUX_AGY_WRAPPER_SHIM_ROOT": str(shims / SURFACE),
    }
    try:
        _ = subprocess.run(
            [str(path), "--model", "m", "-i", "hello"],
            env=environment,
            check=True,
            timeout=GUARD_S,
            stdin=subprocess.DEVNULL,
        )
    except subprocess.TimeoutExpired as error:
        message = f"agy wrapper and pane shim looped for {GUARD_S} s"
        raise AssertionError(message) from error
    return [str(item) for item in json.loads(result.read_text(encoding="utf-8"))]


def main() -> int:
    """Run both cases; print one line each and exit 1 when one fails."""
    failed = 0
    for own_shim in (True, False):
        with tempfile.TemporaryDirectory(prefix="cmux-agy-shim-loop-") as folder:
            try:
                argv = run_case(Path(folder), own_shim=own_shim)
            except AssertionError as error:
                argv = [str(error)]
        # The real agy got its own result path first, then the launch arguments.
        if argv[1:] == ["--model", "m", "-i", "hello"]:
            _ = sys.stdout.write(f"PASS own_shim={own_shim}\n")
        else:
            failed += 1
            _ = sys.stdout.write(f"FAIL own_shim={own_shim}: {argv}\n")
    return int(bool(failed))


if __name__ == "__main__":
    os.chdir(ROOT)
    sys.exit(main())
