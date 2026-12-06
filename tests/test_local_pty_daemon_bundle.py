"""The app build bundles cmuxd-local-pty, built with a pinned, checksummed Go.

Without Resources/bin/cmuxd-local-pty a built app answers that the persistent
terminal daemon is unavailable. These checks read the Xcode project and run
scripts/build-local-pty-daemon.sh with a fake Go or a fake archive, so they
need neither Go nor the network. Each test takes well under a second.
"""

import os
import re
import tempfile
import unittest
import subprocess

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PINNED = "go1.26.11"
SCRIPT = ROOT / "scripts/build-local-pty-daemon.sh"
PROJECT = ROOT / "cmux.xcodeproj/project.pbxproj"
BUNDLED = "$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/bin/cmuxd-local-pty"
SHELL_PHASE = re.compile(
    r"\t\t([0-9A-F]{8,24}) /\* [^*]+ \*/ = \{\s*isa = PBXShellScriptBuildPhase;"
    r"(.*?)\n\t\t\};",
    re.DOTALL,
)

# A stand-in go: reports FAKE_GO_VERSION, logs each build's environment and
# writes a thin slice of /usr/bin/true (a real Mach-O) for the GOARCH asked.
FAKE_GO = """#!/bin/bash
if [ "$1" = env ] && [ "$2" = GOVERSION ]; then echo "$FAKE_GO_VERSION"; exit 0; fi
if [ "$1" = version ]; then echo "go version $FAKE_GO_VERSION"; exit 0; fi
out=""; prev=""
for arg in "$@"; do [ "$prev" = -o ] && out="$arg"; prev="$arg"; done
echo "CGO_ENABLED=$CGO_ENABLED GOOS=$GOOS GOARCH=$GOARCH" \
  "GOTOOLCHAIN=$GOTOOLCHAIN GOFLAGS=$GOFLAGS ARGS=$*" >> "$FAKE_GO_LOG"
case "$GOARCH" in arm64) slice=arm64e ;; amd64) slice=x86_64 ;; *) exit 9 ;; esac
exec /usr/bin/lipo /usr/bin/true -thin "$slice" -output "$out"
"""


def app_target_phase_ids(project: str) -> set[str]:
    """Return the build phase ids listed by the cmux app target."""
    target = re.search(
        r"/\* cmux \*/ = \{\s*isa = PBXNativeTarget;(.*?)\n\t\t\};", project, re.DOTALL
    )
    assert target is not None, "the cmux app target is missing"
    phases = re.search(r"buildPhases = \((.*?)\);", target.group(1), re.DOTALL)
    assert phases is not None, "the cmux app target lists no build phases"
    return set(re.findall(r"([0-9A-F]{8,24}) /\*", phases.group(1)))


def make_fake_go(work: Path) -> Path:
    """Write the fake go into work and return its path."""
    fake = work / "go"
    _ = fake.write_text(FAKE_GO, encoding="utf-8")
    fake.chmod(0o755)
    return fake


def run_script(
    arguments: list[str], environment: dict[str, str]
) -> subprocess.CompletedProcess[str]:
    """Run the build script with a bare PATH plus the given environment."""
    return subprocess.run(
        ["/bin/bash", str(SCRIPT), *arguments],
        env={"PATH": "/usr/bin:/bin"} | environment,
        capture_output=True,
        text=True,
        check=False,
        timeout=60,
    )


class LocalPTYDaemonBundleTests(unittest.TestCase):
    """The daemon is part of every app build, at the pinned Go version."""

    def test_app_target_runs_the_daemon_build_into_resources_bin(self):
        """The cmux target has a phase writing bin/cmuxd-local-pty for $ARCHS."""
        project = PROJECT.read_text(encoding="utf-8")
        phases = SHELL_PHASE.finditer(project)
        bodies = {match.group(1): match.group(2) for match in phases}
        daemon = [key for key, body in bodies.items() if "local-pty-daemon" in body]
        assert len(daemon) == 1, "no single phase runs build-local-pty-daemon.sh"
        body = bodies[daemon[0]]
        assert BUNDLED in body, "the phase does not declare the bundled daemon output"
        assert '\\"${ARCHS}\\"' in body, "the phase does not build every app arch"
        assert daemon[0] in app_target_phase_ids(project), "the app does not run it"

    def test_explicit_go_at_another_version_is_refused(self):
        """CMUX_GO_BINARY at any version but the pin stops the build."""
        with tempfile.TemporaryDirectory() as folder:
            work = Path(folder)
            result = run_script(
                [str(work / "out"), "arm64"],
                {
                    "HOME": folder,
                    "FAKE_GO_VERSION": "go1.25.0",
                    "CMUX_GO_BINARY": str(make_fake_go(work)),
                },
            )
            assert result.returncode != 0, result.stdout
            assert PINNED in result.stderr, result.stderr
            assert not (work / "out").exists()

    def test_pinned_go_builds_a_static_readonly_slice_per_architecture(self):
        """Each arch is built read-only without cgo, then joined by lipo."""
        with tempfile.TemporaryDirectory() as folder:
            work = Path(folder)
            log = work / "go.log"
            output = work / "bundle/bin/cmuxd-local-pty"
            result = run_script(
                [str(output), "arm64 x86_64 arm64"],
                {
                    "HOME": folder,
                    "FAKE_GO_LOG": str(log),
                    "FAKE_GO_VERSION": PINNED,
                    "CMUX_GO_BINARY": str(make_fake_go(work)),
                },
            )
            assert result.returncode == 0, result.stderr
            builds = log.read_text(encoding="utf-8").splitlines()
            assert len(builds) == 2, builds
            settings = ("CGO_ENABLED=0", "GOOS=darwin", "GOTOOLCHAIN=local")
            for build, goarch in zip(builds, ("arm64", "amd64"), strict=True):
                assert f"GOARCH={goarch}" in build, build
                assert all(setting in build for setting in settings), build
                assert "GOFLAGS=-mod=readonly" in build, build
                assert "build -trimpath -buildvcs=false" in build, build
                assert build.endswith("./cmd/cmuxd-remote"), build
            archs = subprocess.run(
                ["/usr/bin/lipo", "-archs", str(output)],
                capture_output=True,
                text=True,
                check=True,
            ).stdout.split()
            assert sorted(archs) == ["arm64e", "x86_64"], archs
            assert os.access(output, os.X_OK)

    def test_downloaded_archive_that_fails_its_checksum_is_refused(self):
        """A fetched Go archive is unpacked only when its SHA-256 is the pinned one."""
        with tempfile.TemporaryDirectory() as folder:
            work = Path(folder)
            cache = work / "cache"
            archive = work / "go.tar.gz"
            _ = make_fake_go(work)
            _ = subprocess.run(
                ["/usr/bin/tar", "-czf", str(archive), "-C", folder, "go"], check=True
            )
            result = run_script(
                [str(work / "out"), "arm64"],
                {
                    "HOME": folder,
                    "FAKE_GO_VERSION": PINNED,
                    "CMUX_GO_TOOLCHAIN_CACHE": str(cache),
                    "CMUX_GO_ARCHIVE_URL": archive.as_uri(),
                },
            )
            assert result.returncode != 0, result.stdout
            assert "does not match its pinned SHA-256" in result.stderr, result.stderr
            assert [path.name for path in cache.iterdir()] == []
            assert not (work / "out").exists()


if __name__ == "__main__":
    _ = unittest.main()
