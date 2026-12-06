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
explicitly ends the terminal session. A Mac restart ends the process.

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
   lets the daemon replay its own scrollback once. If the slot is missing or
   closed, the daemon command fails without spawning a replacement.
   The app commits substantive changes to the persistent surface's resume
   binding synchronously. A repeated report with a fresh timestamp leaves the
   existing snapshot write schedule in place.
4. Explicit close takes the same slot lock as startup, marks the slot closed,
   and requests shutdown through the authenticated socket. The marker also
   blocks an attachment whose startup had not started when close occurred.
   Quitting leaves the slot and the agent available for the next attachment.
5. Respawn, including a Claude account move, keeps the surface identity and
   ends the old daemon before a replacement can run. The new daemon gets a
   fresh slot. The app persists that slot before admitting its process.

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

The release packager embeds the app architecture's verified Darwin daemon as
`Contents/Resources/bin/cmuxd-local-pty`. A development build can use a
same-tree daemon by setting `CMUX_LOCAL_PTY_BIN` to its absolute path.
