#!/usr/bin/env bash
# Builds Vmux from this checkout and installs it as its own app, beside any official cmux.
#
#   ./scripts/vmux/install.sh [options]
#
# 1. Checks the tools (Xcode, Rust, git, curl, python3). The Metal toolchain is not needed:
#    the repository has no Metal sources and GhosttyKit comes prebuilt.
# 2. Fetches the submodules and the pinned, checksum-verified prebuilt GhosttyKit (no Zig needed).
# 3. Builds the Release app with xcodebuild for this Mac's architecture, in a clean environment.
# 4. Names it, gives it its own identity, turns off upstream updates, and seals it
#    (ad hoc unless --sign names a signing identity).
# 5. Copies it into the destination folder and registers it with Launch Services.
# 6. Refreshes the account watcher's own copy of the cmux command (~/.vmux/claude-accounts/tool),
#    when it exists and this is the default registered identity.
#
# It quits, kills and launches nothing. An app already at the destination is replaced only with
# --replace, and is then moved into the build folder, never deleted.
#
# Options:
#   --dest <folder>     Where the app goes (default: ~/Applications).
#   --name <name>       App name (default: Vmux).
#   --id <slug>         Identity slug, lower-case letters and digits (default: vmux). It sets the bundle
#                       id com.cmuxterm.app.staging.<slug>, the link scheme <slug>:// and the socket
#                       /tmp/cmux-staging-<slug>.sock. Another slug installs a second copy that does not
#                       share settings, socket or links with an installed Vmux.
#   --work <folder>     Build folder (default: ~/Library/Caches/vmux-build/<slug>). About 10 GB.
#   --sign <identity>   Code signing identity (default: ad hoc). See README "Signing and Gatekeeper".
#   --replace           Replace an app already at the destination (the old one is kept in the build folder).
#   --no-register       Do not register the app with Launch Services (for test installs).
#   --skip-setup        Do not update submodules or GhosttyKit (already in place).
#   -h, --help          Show this help.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DEST_DIR="${HOME}/Applications"
NAME="Vmux"
SLUG="vmux"
WORK=""
SIGN="-"
REPLACE=0
REGISTER=1
SETUP=1
PB=/usr/libexec/PlistBuddy
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
# An address that cannot answer: an empty SUFeedURL would fall back to the official cmux appcast.
DEAD_FEED="https://127.0.0.1:9/vmux-has-no-upstream-updates.xml"

usage() { sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; }
fail() { echo "error: $*" >&2; exit 1; }
step() { echo "==> $*"; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dest) DEST_DIR="${2:?--dest needs a folder}"; shift 2 ;;
    --name) NAME="${2:?--name needs a name}"; shift 2 ;;
    --id) SLUG="${2:?--id needs a slug}"; shift 2 ;;
    --work) WORK="${2:?--work needs a folder}"; shift 2 ;;
    --sign) SIGN="${2:?--sign needs an identity}"; shift 2 ;;
    --replace) REPLACE=1; shift ;;
    --no-register) REGISTER=0; shift ;;
    --skip-setup) SETUP=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown option $1 (see --help)" ;;
  esac
done
[[ "$SLUG" =~ ^[a-z][a-z0-9]{0,31}$ ]] || fail "--id must be lower-case letters and digits, starting with a letter"
[[ "$NAME" =~ ^[A-Za-z0-9][A-Za-z0-9\ ._-]{0,63}$ ]] || fail "--name may hold letters, digits, spaces, '.', '_' and '-'"
BUNDLE_ID="com.cmuxterm.app.staging.${SLUG}"
WORK="${WORK:-${HOME}/Library/Caches/vmux-build/${SLUG}}"
ARCH="$(uname -m)"
DEST_APP="${DEST_DIR%/}/${NAME}.app"

# 1. Tools. Xcode build phases use ~/.cargo/bin and Homebrew, not the login shell's PATH.
step "Checking tools"
[[ "$(uname -s)" == Darwin ]] || fail "Vmux builds on macOS only"
export PATH="${CARGO_HOME:-${HOME}/.cargo}/bin:/opt/homebrew/bin:/usr/local/bin:${PATH}"
xcodebuild -version >/dev/null 2>&1 || fail "full Xcode is required: install it from the App Store, open it once, then run: sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer"
command -v rustup >/dev/null 2>&1 || fail "Rust is required: install it from https://rustup.rs, then open a new terminal"
for tool in git curl python3; do command -v "$tool" >/dev/null 2>&1 || fail "${tool} is required"; done

# 2. Sources the build needs beyond this checkout.
cd "$ROOT"
if [[ "$SETUP" -eq 1 ]]; then
  step "Fetching submodules"
  git submodule update --init --recursive
  step "Fetching the pinned GhosttyKit"
  ./scripts/ensure-ghosttykit.sh
fi
[[ -e GhosttyKit.xcframework ]] || fail "GhosttyKit.xcframework is missing; run without --skip-setup"

# 3. The Release build. A shell inside cmux or Vmux carries CMUX_* variables that build phases
# must not see, hence env -i. The app's Release entitlements ask for a keychain group that needs a
# paid team ID, so they are cleared to allow ad hoc signing. Go (cloud tunnel) and Zig (Ghostty's
# command-line helper) are optional: without them those two parts are stubs.
mkdir -p "$WORK"
WORK="$(cd "$WORK" && pwd -P)"
DD="${WORK}/dd"
LOG="${WORK}/build.log"
step "Building Vmux (Release, ${ARCH}); log: ${LOG}"
if ! env -i HOME="$HOME" USER="${USER:-$(id -un)}" LOGNAME="${LOGNAME:-$(id -un)}" SHELL=/bin/zsh \
  TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 PATH="$PATH" \
  CMUX_WIREGUARD_GO_REQUIRE=0 CMUX_SKIP_ZIG_BUILD=1 \
  xcodebuild -project cmux.xcodeproj -scheme cmux -configuration Release \
    -destination "platform=macOS,arch=${ARCH}" -derivedDataPath "$DD" \
    ARCHS="$ARCH" ONLY_ACTIVE_ARCH=YES CODE_SIGN_ENTITLEMENTS= \
    CMUX_AUTH_CALLBACK_SCHEME="$SLUG" CMUX_SIDEBAR_EXTENSION_POINT_ID="${BUNDLE_ID}.cmux.sidebar" \
    build >"$LOG" 2>&1; then
  grep -E 'error:|\*\* BUILD FAILED' "$LOG" | head -20 >&2 || true
  fail "the build failed; see ${LOG}"
fi
BUILT="${DD}/Build/Products/Release/cmux.app"
[[ -d "$BUILT" ]] || fail "no app at ${BUILT}"
# xcodebuild registers its products, which carry the official cmux bundle id: forget them.
while IFS= read -r -d '' bundle; do
  "$LSREGISTER" -u "$bundle" >/dev/null 2>&1 || true
done < <(find "${DD}/Build/Products" -name '*.app' -type d -prune -print0)

# 4. Packaging, on a copy in the build folder.
STAGE="${WORK}/${NAME}.app"
step "Packaging ${STAGE}"
rm -rf "$STAGE"
/usr/bin/ditto "$BUILT" "$STAGE"
PLIST="${STAGE}/Contents/Info.plist"
plist_set() { "$PB" -c "Set :$1 $3" "$PLIST" 2>/dev/null || "$PB" -c "Add :$1 $2 $3" "$PLIST"; }
plist_set CFBundleName string "$NAME"
plist_set CFBundleDisplayName string "$NAME"
plist_set CFBundleIdentifier string "$BUNDLE_ID"
"$PB" -c "Print :LSEnvironment" "$PLIST" >/dev/null 2>&1 || "$PB" -c "Add :LSEnvironment dict" "$PLIST"
# Links Vmux makes and the sign-in answer it expects use its own scheme.
plist_set LSEnvironment:CMUX_AUTH_CALLBACK_SCHEME string "$SLUG"
# The socket answers only processes started inside this app.
plist_set LSEnvironment:CMUX_SOCKET_MODE string cmuxOnly
# The bundled cmux command reports its own errors to Sentry unless this is set.
plist_set LSEnvironment:CMUX_CLI_SENTRY_DISABLED string 1
# No update from the official cmux feed: the staging bundle id already disables the updater.
plist_set SUEnableAutomaticChecks bool false
plist_set SUFeedURL string "$DEAD_FEED"
# The About panel, "About", "Quit" and the quit dialog show the app's name from compiled strings.
python3 - "$STAGE" "$NAME" <<'PY'
"""Rename cmux to the app name in the four compiled strings that show the app's own name."""
import glob
import plistlib
import re
import sys

app, name = sys.argv[1], sys.argv[2]
keys = ("about.appName", "menu.app.about", "menu.quitCmux", "dialog.quitCmux.title")
changed = 0
for table in glob.glob(f"{app}/Contents/Resources/*.lproj/Localizable.strings"):
    with open(table, "rb") as handle:
        raw = handle.read()
    if raw[:2] in (b"\xff\xfe", b"\xfe\xff"):
        # Xcode may write UTF-16 XML tables, which plistlib does not read as is.
        raw = raw.decode("utf-16").replace('encoding="UTF-16"', 'encoding="UTF-8"', 1).encode("utf-8")
    strings = plistlib.loads(raw)
    for key in keys:
        if isinstance(strings.get(key), str) and "cmux" in strings[key]:
            strings[key] = re.sub(r"\bcmux\b", name, strings[key])
            changed += 1
    with open(table, "wb") as handle:
        plistlib.dump(strings, handle, fmt=plistlib.FMT_BINARY)
print(f"app name strings changed: {changed}")
if changed == 0:
    sys.exit("error: no app name string found to change")
PY
# The bundled cmux command looks for each package's resource bundle beside itself.
for res in "$STAGE"/Contents/Resources/*.bundle; do
  [[ -d "$res" ]] || continue
  link="${STAGE}/Contents/Resources/bin/$(basename "$res")"
  [[ -L "$link" || -e "$link" ]] || ln -s "../$(basename "$res")" "$link"
done
/usr/bin/codesign --force --sign "$SIGN" --timestamp=none --generate-entitlement-der "$STAGE"
/usr/bin/codesign --verify --deep --strict "$STAGE"
"${STAGE}/Contents/Resources/bin/cmux" --version >/dev/null || fail "the bundled cmux command does not run"

# 5. Install.
step "Installing ${DEST_APP}"
if pgrep -f "^${DEST_APP}/Contents/MacOS/" >/dev/null 2>&1; then
  fail "${DEST_APP} is running; quit it first"
fi
if [[ -e "$DEST_APP" ]]; then
  [[ "$REPLACE" -eq 1 ]] || fail "${DEST_APP} exists; add --replace to keep it aside and install this build"
  kept="${WORK}/replaced-${NAME}-$(date '+%Y%m%d-%H%M%S').app"
  mv "$DEST_APP" "$kept"
  "$LSREGISTER" -u "$kept" >/dev/null 2>&1 || true
  echo "previous app kept at ${kept}"
fi
mkdir -p "$DEST_DIR"
/usr/bin/ditto "$STAGE" "$DEST_APP"
/usr/bin/codesign --verify --deep --strict "$DEST_APP"
if [[ "$REGISTER" -eq 1 ]]; then
  "$LSREGISTER" -f "$DEST_APP"
  "$LSREGISTER" -u "$STAGE" >/dev/null 2>&1 || true
fi

# 6. The account watcher (LaunchAgent ai.vmux.claude-account-watch) runs its own copy of the cmux
# command, ~/.vmux/claude-accounts/tool/cmux, so it keeps running while the app is replaced. An
# install refreshes that copy, else the watcher keeps old code (7 Dec 2026: a 16 Nov copy grew
# about 7 GB an hour after the fix was installed in the app). Only for the default identity
# registered here, and only where the copy exists. The old binary stays as cmux.previous (a hard
# link: no copy). Kills nothing: the watcher runs the new copy from its next start.
refresh_watch_tool() {
  local app="$1" tool="$2" res
  [[ -x "${tool}/cmux" ]] || return 0
  step "Refreshing the account watcher's cmux copy in ${tool}"
  for res in "${app}/Contents/Resources/"*.bundle; do
    [[ -d "$res" ]] && /usr/bin/ditto "$res" "${tool}/$(basename "$res")"
  done
  /usr/bin/ditto "${app}/Contents/Resources/bin/cmux" "${tool}/.cmux.new"
  "${tool}/.cmux.new" --version >/dev/null || fail "the new watcher copy does not run; ${tool}/cmux is unchanged"
  ln -f "${tool}/cmux" "${tool}/cmux.previous"
  mv -f "${tool}/.cmux.new" "${tool}/cmux"
  echo "watcher copy refreshed; to run it now: launchctl kickstart -k gui/$(id -u)/ai.vmux.claude-account-watch"
}
if [[ "$SLUG" == vmux && "$REGISTER" -eq 1 ]]; then
  refresh_watch_tool "$DEST_APP" "${HOME}/.vmux/claude-accounts/tool"
fi

echo
echo "Installed ${DEST_APP}"
echo "  bundle id ${BUNDLE_ID}, $("${DEST_APP}/Contents/Resources/bin/cmux" --version)"
echo "Open it from Finder or with: open \"${DEST_APP}\""
