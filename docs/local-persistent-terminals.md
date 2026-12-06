# Local persistent terminals

Create a persistent local terminal with `cmux workspace create --persistent`.
Pass `--cwd` to choose its directory and `--command` to start an agent, for
example `cmux workspace create --persistent --cwd . --command claude`. The
wrapped command resolves Claude Code and Codex through the normal agent shims.
The option applies to the workspace's first terminal and accepts a local
workspace without a custom layout.

The window attaches to a local daemon over a private Unix socket. The daemon
owns the terminal process and has no window lifecycle. Quit or relaunch Vmux
under the same app profile to reattach. Closing the terminal or its workspace
explicitly ends the terminal session. A Mac restart ends the daemon and its
process; the next launch starts the slot again and resumes the agent.

## Ownership and restore

1. Workspace creation allocates a unique slot and holds the Ghostty surface
   until the session snapshot containing that slot is written. A failed
   snapshot write refuses the launch.
2. The attachment starts the existing persistent daemon with a local protocol
   version and a state directory within Application Support for the bundle.
   The helper resolves the state path before deriving its socket name.
   The daemon owns the PTY and uses its existing authenticated attachment,
   replay, resize and shutdown operations. Its original shell keeps the
   workspace and surface environment, directory and wrapper paths.
3. Relaunch restores the surface and its slot from the snapshot. It attaches
   in existing-only mode. The restore suppresses automatic agent startup and
   lets the daemon replay its own scrollback once. Restore first asks the
   daemon for the slot's state (`local-pty status`: live, gone or closed).
   When no daemon holds the slot and it was not closed (the Mac restarted),
   the surface restores like a plain one: a new daemon starts on the same
   slot and runs the agent's resume command, then a login shell. A closed
   slot is never started again; its attachment fails without a replacement.
   The app commits substantive changes to the persistent surface's resume
   binding synchronously. A repeated report with a fresh timestamp leaves the
   existing snapshot write schedule in place.
4. Explicit close takes the same slot lock as startup, marks the slot closed,
   and requests shutdown through the authenticated socket. The marker also
   blocks an attachment whose startup had not started when close occurred.
   Quitting leaves the slot and the agent available for the next attachment.
5. Respawn, including a Claude account move, keeps the surface identity and
   ends the old daemon before a replacement can run. The new daemon gets a
   fresh slot. The app persists that slot before admitting its process; if
   that write fails, the replacement still starts (the old agent has ended)
   and an error is logged.
6. After a successful startup restore, the app sweeps once in the
   background (`local-pty sweep`): every slot that no live surface owns and
   that started before the sweep, such as a workspace that was not restored,
   is closed, which stops its daemon and agent, and its folder is removed.
   Closed slots from earlier runs are removed too. A launch that restores
   nothing (a missing or unreadable session) never sweeps.
7. An attachment exits with the session command's exit code (128 plus the
   signal number when a signal ended it), carried by `pty.exit`.

The daemon retains at most 1 MiB of scrollback per terminal. Relaying B bytes
takes O(B) time, and the relay handles input in bounded chunks. Reattachment
uses a direct slot lookup and takes O(R) time to replay R retained bytes.
Creating a workspace requires one synchronous snapshot write whose time and
temporary space scale with the app session snapshot. One private state
directory and a bounded daemon log are retained for each slot. Closed slots
retain their start fence. The feature adds one daemon process per persistent
terminal.

## Verification

`tests/check_local_persistent_terminal.py` exercises a tagged scratch copy of
the app with a disposable profile. It compares process start identity, tests
input after reattachment and checks explicit close. The transport fixture
`tests/check_local_pty_transport.py` exercises the daemon without a GUI.
Both accept the `cmuxd-remote` binary built from `daemon/remote`.

Every app build makes `Contents/Resources/bin/cmuxd-local-pty` in its
"Build Local PTY Daemon" phase (`scripts/build-local-pty-daemon.sh`): a
static build per app architecture, joined with lipo. Go is pinned to the
version and archive SHA-256 written in that script; it is used from
`CMUX_GO_BINARY` or PATH only at exactly that version, else downloaded once
into `~/Library/Caches/cmux-build/go` after its checksum matches. Modules
stay pinned by `daemon/remote/go.sum`. The release packager may replace the
binary with the app architecture's verified release asset. A development
build can use a same-tree daemon by setting `CMUX_LOCAL_PTY_BIN` to its
absolute path.

`tests/check_local_pty_lifecycle.py` checks the status, sweep and exit-code
verbs on a daemon binary, and `tests/check_local_persistent_recovery.py`
checks a tagged app: the bundled daemon, the resume after a modeled restart
and the sweep of an orphan.
