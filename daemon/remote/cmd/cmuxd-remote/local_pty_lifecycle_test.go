package main

import (
	"bytes"
	"io"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

// localPTYTestRoot points the daemon at a private local-v1 state root and a
// short socket folder, the way `local-pty` sets them, and returns the root.
// The root is resolved like runLocalPTY resolves it, because the socket name
// is derived from the root's spelling.
func localPTYTestRoot(t *testing.T) string {
	t.Helper()
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatalf("resolve state root: %v", err)
	}
	socketBase, err := os.MkdirTemp("/tmp", "cmuxd-local-life-*")
	if err != nil {
		t.Fatalf("create short socket base: %v", err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(socketBase) })
	t.Setenv("CMUX_REMOTE_DAEMON_ROOT", root)
	t.Setenv("CMUX_REMOTE_DAEMON_SOCKET_DIR", socketBase)
	t.Setenv(localPTYProtocolEnv, localPTYProtocolVersion)
	return root
}

// startLocalPTYTestDaemon serves one slot in process, like the spawned daemon
// does but without its daemon.lock, and returns the server's exit channel.
func startLocalPTYTestDaemon(t *testing.T, slot string) (persistentDaemonPaths, string, <-chan error) {
	t.Helper()
	paths, err := persistentDaemonPathsForSlot(slot)
	if err != nil {
		t.Fatalf("resolve persistent daemon paths: %v", err)
	}
	if paths, err = ensurePersistentDaemonDirectory(paths); err != nil {
		t.Fatalf("create persistent daemon directories: %v", err)
	}
	token, err := persistentDaemonToken(paths)
	if err != nil {
		t.Fatalf("create persistent daemon token: %v", err)
	}
	listener, err := net.Listen("unix", paths.socket)
	if err != nil {
		t.Fatalf("listen unix: %v", err)
	}
	done := make(chan error, 1)
	go func() {
		done <- servePersistentDaemonWithVerifier(listener, persistentDaemonFixedTokenVerifier(token), io.Discard)
	}()
	t.Cleanup(func() { _ = listener.Close() })
	return paths, token, done
}

// runLocalPTYForTest runs one `local-pty` command and returns its exit code
// and output.
func runLocalPTYForTest(t *testing.T, args ...string) (int, string, string) {
	t.Helper()
	var stdout, stderr bytes.Buffer
	code := runLocalPTY(args, strings.NewReader(""), &stdout, &stderr)
	return code, stdout.String(), stderr.String()
}

// The exit code of the session's command reaches every attachment on
// pty.exit, so a local attachment can exit with it; a signal reads as 128+N.
func TestPersistentPTYExitEventCarriesCommandExitCode(t *testing.T) {
	localPTYTestRoot(t)
	paths, token, _ := startLocalPTYTestDaemon(t, "exit-code-slot")
	conn, reader, writer := openPersistentTestClient(t, paths.socket, token)
	defer conn.Close()
	for index, test := range []struct {
		command string
		want    float64
	}{
		{command: "exit 7", want: 7},
		{command: "kill -TERM $$", want: 128 + float64(syscall.SIGTERM)},
		{command: "true", want: 0},
	} {
		session := "exit-code-session-" + string(rune('a'+index))
		attach := persistentTestRPCCall(t, conn, reader, writer, rpcRequest{
			ID:     index + 1,
			Method: "pty.attach",
			Params: map[string]any{
				"session_id": session, "attachment_id": session + "-attachment",
				"client_attachment_token": session + "-token", "cols": 80, "rows": 24,
				"command": test.command,
			},
		})
		if ok, _ := attach["ok"].(bool); !ok {
			t.Fatalf("pty.attach %q failed: %v", test.command, attach)
		}
		exit := readPersistentTestEvent(t, conn, reader, func(frame map[string]any) bool {
			return frame["event"] == "pty.exit" && frame["session_id"] == session
		})
		if got, ok := exit["exit_code"].(float64); !ok || got != test.want {
			t.Fatalf("pty.exit for %q = %v, want exit_code %v", test.command, exit, test.want)
		}
	}
}

// status tells restore whether a slot's daemon survived: live while a daemon
// holds daemon.lock, gone after a reboot (nothing holds it, or no folder at
// all), closed once the slot was closed; and it never creates a folder.
func TestLocalPTYStatusReportsLiveGoneAndClosed(t *testing.T) {
	root := localPTYTestRoot(t)
	status := func(slot string) string {
		t.Helper()
		code, stdout, stderr := runLocalPTYForTest(t, "status", "--state-dir", root, "--slot", slot)
		if code != 0 {
			t.Fatalf("status %s exit code = %d, stderr = %q", slot, code, stderr)
		}
		return strings.TrimSpace(stdout)
	}
	if got := status("never-started"); got != localPTYSlotGone {
		t.Fatalf("status of a slot with no folder = %q, want gone", got)
	}
	if _, err := os.Lstat(filepath.Join(root, localPTYProtocolVersion, "never-started")); !os.IsNotExist(err) {
		t.Fatalf("status created the slot folder: %v", err)
	}

	paths, err := persistentDaemonPathsForSlot("rebooted")
	if err != nil {
		t.Fatalf("resolve paths: %v", err)
	}
	if paths, err = ensurePersistentDaemonDirectory(paths); err != nil {
		t.Fatalf("create slot: %v", err)
	}
	lockFile, err := os.OpenFile(paths.lockFile, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		t.Fatalf("open daemon.lock: %v", err)
	}
	defer lockFile.Close()
	if got := status("rebooted"); got != localPTYSlotGone {
		t.Fatalf("status with an unheld daemon.lock = %q, want gone", got)
	}
	if err := syscall.Flock(int(lockFile.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		t.Fatalf("hold daemon.lock: %v", err)
	}
	if got := status("rebooted"); got != localPTYSlotLive {
		t.Fatalf("status with a held daemon.lock = %q, want live", got)
	}
	if err := os.WriteFile(filepath.Join(paths.root, "closed"), nil, 0o600); err != nil {
		t.Fatalf("mark closed: %v", err)
	}
	if got := status("rebooted"); got != localPTYSlotClosed {
		t.Fatalf("status of a closed slot = %q, want closed", got)
	}
}

// sweep ends every slot that no live surface owns and was started before the
// cutoff: a live orphan's daemon and agent are stopped and its state removed,
// an old closed slot is removed, a kept or recent slot is left as it is.
func TestLocalPTYSweepEndsOrphansAndKeepsOwnedOrRecentSlots(t *testing.T) {
	root := localPTYTestRoot(t)
	old := time.Now().Add(-time.Hour)
	makeSlot := func(slot string, closed bool) string {
		t.Helper()
		paths, lock, err := lockLocalPTY(slot)
		if err != nil {
			t.Fatalf("create slot %s: %v", slot, err)
		}
		_ = lock.Close()
		if closed {
			if err := os.WriteFile(filepath.Join(paths.root, "closed"), nil, 0o600); err != nil {
				t.Fatalf("mark %s closed: %v", slot, err)
			}
			_ = os.Chtimes(filepath.Join(paths.root, "closed"), old, old)
		}
		_ = os.Chtimes(filepath.Join(paths.root, "local-control.lock"), old, old)
		return paths.root
	}

	orphanPaths, token, orphanDone := startLocalPTYTestDaemon(t, "orphan")
	conn, reader, writer := openPersistentTestClient(t, orphanPaths.socket, token)
	attach := persistentTestRPCCall(t, conn, reader, writer, rpcRequest{
		ID: 1, Method: "pty.attach",
		Params: map[string]any{
			"session_id": "orphan", "attachment_id": "orphan-attachment",
			"client_attachment_token": "orphan-token", "cols": 80, "rows": 24, "command": "sleep 60",
		},
	})
	if ok, _ := attach["ok"].(bool); !ok {
		t.Fatalf("pty.attach failed: %v", attach)
	}
	_ = conn.Close()
	orphan := makeSlot("orphan", false)
	oldClosed := makeSlot("old-closed", true)
	kept := makeSlot("kept", false)
	recent := makeSlot("recent", false)
	_ = os.Chtimes(filepath.Join(recent, "local-control.lock"), time.Now(), time.Now())

	cutoff := time.Now().Add(-time.Minute).Unix()
	code, stdout, stderr := runLocalPTYForTest(t, "sweep", "--state-dir", root, "--keep", "kept,unknown",
		"--before", strconv.FormatInt(cutoff, 10))
	if code != 0 {
		t.Fatalf("sweep exit code = %d, stderr = %q", code, stderr)
	}
	for _, line := range []string{"orphan closed-orphan", "old-closed removed-closed", "recent kept-recent"} {
		if !strings.Contains(stdout, line+"\n") {
			t.Fatalf("sweep output = %q, want line %q", stdout, line)
		}
	}
	select {
	case <-orphanDone:
	case <-time.After(3 * time.Second):
		t.Fatalf("the orphan's daemon was not stopped by the sweep")
	}
	for _, gone := range []string{orphan, oldClosed} {
		if _, err := os.Lstat(gone); !os.IsNotExist(err) {
			t.Fatalf("swept slot %s still exists: %v", gone, err)
		}
	}
	for _, left := range []string{kept, recent} {
		if _, err := os.Lstat(filepath.Join(left, "closed")); !os.IsNotExist(err) {
			t.Fatalf("sweep touched slot %s: %v", left, err)
		}
	}
}
