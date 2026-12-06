#!/usr/bin/env bash
# Build cmuxd-local-pty, the daemon behind `workspace create --persistent`
# (cmuxd-remote from daemon/remote, run as `local-pty ...`), into the app at
# Contents/Resources/bin/cmuxd-local-pty. Without it the app answers that the
# local terminal daemon is unavailable.
#
# Runs as the cmux app target's "Build Local PTY Daemon" phase and standalone:
#   scripts/build-local-pty-daemon.sh <output> [archs]
#
# Go is pinned, and never taken from PATH at another version:
#   GO_VERSION below, with the SHA-256 of go.dev's official darwin archives.
#   1. CMUX_GO_BINARY: an explicit go; it must report exactly GO_VERSION.
#   2. `go` on PATH (Xcode phases get the usual install folders), only when it
#      reports exactly GO_VERSION.
#   3. The cache: ${CMUX_GO_TOOLCHAIN_CACHE:-~/Library/Caches/cmux-build/go}.
#   4. Otherwise the archive is downloaded once from dl.google.com into the
#      cache, checked against the pinned SHA-256 before it is unpacked
#      (64 MB download, about 230 MB unpacked).
#      CMUX_GO_ARCHIVE_URL may name a mirror; the pinned SHA-256 still applies.
# Modules are pinned by daemon/remote/go.sum: -mod=readonly fails rather than
# rewrite it, GOTOOLCHAIN=local never fetches another Go. Builds are offline
# once the toolchain and go.sum's modules (GOMODCACHE) are cached; Go's build
# cache makes a rebuild with unchanged sources take about a second.
#
# The binary is static (CGO_ENABLED=0), built per architecture of `archs`
# (default: the host's) and joined with lipo, then signed ad hoc so a Debug
# bundle can run it; release signing re-signs every Resources/bin helper, and
# the release packager may replace it with the attested release asset.
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "usage: $0 <output> [archs]" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DAEMON_DIR="${ROOT}/daemon/remote"
OUTPUT="$1"
ARCH_LIST="${2:-}"

GO_VERSION="1.26.11"
# sha256 of go${GO_VERSION}.darwin-<arch>.tar.gz, from https://go.dev/dl/?mode=json
GO_SHA256_ARM64="e3a42e67a7a8acf450ebada2b074c7ca863000ca514907b7185b45e8f5cdff57"
GO_SHA256_AMD64="394baae971332f2bc783d6e2004ae57101479bd3b06ed8209a3fe3570d4ce498"

# Xcode build phases do not inherit a login-shell PATH.
export PATH="/usr/local/go/bin:/opt/homebrew/bin:/usr/local/bin:${HOME}/go/bin:${PATH}"

# Print the Go version a go binary reports, or nothing when it cannot run.
go_version_of() {
  GOTOOLCHAIN=local "$1" env GOVERSION 2>/dev/null || true
}

# Print the path of a go binary at exactly GO_VERSION, downloading and
# verifying the pinned archive into the cache when none is found.
resolve_go() {
  local wanted="go${GO_VERSION}" candidate host sha cache dir archive staging
  if [[ -n "${CMUX_GO_BINARY:-}" ]]; then
    if [[ "$(go_version_of "$CMUX_GO_BINARY")" != "$wanted" ]]; then
      echo "error: CMUX_GO_BINARY=${CMUX_GO_BINARY} is not ${wanted}, the pinned Go for cmuxd-local-pty" >&2
      return 1
    fi
    echo "$CMUX_GO_BINARY"
    return 0
  fi
  candidate="$(command -v go || true)"
  if [[ -n "$candidate" && "$(go_version_of "$candidate")" == "$wanted" ]]; then
    echo "$candidate"
    return 0
  fi
  case "$(uname -m)" in
    arm64) host=arm64 sha="$GO_SHA256_ARM64" ;;
    x86_64) host=amd64 sha="$GO_SHA256_AMD64" ;;
    *) echo "error: no pinned Go archive for host $(uname -m)" >&2; return 1 ;;
  esac
  cache="${CMUX_GO_TOOLCHAIN_CACHE:-${HOME}/Library/Caches/cmux-build/go}"
  dir="${cache}/${wanted}.darwin-${host}"
  if [[ "$(go_version_of "${dir}/go/bin/go")" == "$wanted" ]]; then
    echo "${dir}/go/bin/go"
    return 0
  fi
  mkdir -p "$cache"
  archive="$(mktemp "${cache}/${wanted}.XXXXXX")"
  staging="$(mktemp -d "${cache}/${wanted}.unpack.XXXXXX")"
  # shellcheck disable=SC2064 # expand now: the paths are this call's own.
  trap "rm -rf '$archive' '$staging'" RETURN
  echo "cmuxd-local-pty: downloading pinned ${wanted} for darwin-${host}" >&2
  curl -fsSL --retry 2 -o "$archive" "${CMUX_GO_ARCHIVE_URL:-https://dl.google.com/go/${wanted}.darwin-${host}.tar.gz}"
  if [[ "$(shasum -a 256 "$archive" | awk '{print $1}')" != "$sha" ]]; then
    echo "error: ${wanted}.darwin-${host}.tar.gz does not match its pinned SHA-256; refusing it" >&2
    return 1
  fi
  tar -xzf "$archive" -C "$staging"
  # A folder left by an interrupted unpack is not a toolchain (checked above);
  # mv would nest the new one inside it.
  if [[ -e "$dir" && "$(go_version_of "${dir}/go/bin/go")" != "$wanted" ]]; then
    rm -rf "$dir"
  fi
  # Another build may have unpacked it meanwhile; the first rename wins.
  mv "$staging" "$dir" 2>/dev/null || true
  if [[ "$(go_version_of "${dir}/go/bin/go")" != "$wanted" ]]; then
    echo "error: the unpacked toolchain at ${dir} is not ${wanted}" >&2
    return 1
  fi
  echo "${dir}/go/bin/go"
}

# Map an Xcode architecture to GOARCH.
go_arch_for() {
  case "$1" in
    arm64|arm64e) echo arm64 ;;
    x86_64) echo amd64 ;;
    *) echo "error: unsupported architecture for cmuxd-local-pty: $1" >&2; return 1 ;;
  esac
}

if [[ -z "$ARCH_LIST" ]]; then
  ARCH_LIST="$(uname -m)"
fi
GO_BIN="$(resolve_go)"
WORK_DIR="${TARGET_TEMP_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/cmuxd-local-pty.XXXXXX")}/cmuxd-local-pty"
mkdir -p "$WORK_DIR" "$(dirname "$OUTPUT")"
echo "cmuxd-local-pty: building with $("$GO_BIN" version) for: ${ARCH_LIST}"

slices=()
seen=" "
for arch in $ARCH_LIST; do
  goarch="$(go_arch_for "$arch")"
  case "$seen" in *" $goarch "*) continue ;; esac
  seen="${seen}${goarch} "
  slice="${WORK_DIR}/cmuxd-local-pty-${goarch}"
  env CGO_ENABLED=0 GOOS=darwin GOARCH="$goarch" GOTOOLCHAIN=local GOFLAGS=-mod=readonly \
    "$GO_BIN" -C "$DAEMON_DIR" build -trimpath -buildvcs=false \
    -ldflags "-s -w -X main.version=${MARKETING_VERSION:-dev}" -o "$slice" ./cmd/cmuxd-remote
  slices+=("$slice")
done

staged="${OUTPUT}.tmp"
if [[ "${#slices[@]}" -eq 1 ]]; then
  cp "${slices[0]}" "$staged"
else
  lipo -create -output "$staged" "${slices[@]}"
fi
chmod 755 "$staged"
/usr/bin/codesign --force --sign - --timestamp=none "$staged"
mv -f "$staged" "$OUTPUT"
echo "cmuxd-local-pty: wrote ${OUTPUT} ($(lipo -archs "$OUTPUT"))"
