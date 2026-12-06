package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"github.com/creack/pty"
)

const (
	localPTYProtocolEnv     = "CMUX_LOCAL_PTY_PROTOCOL"
	localPTYProtocolVersion = "local-v1"
)

// Slot states printed by `local-pty status`.
const (
	localPTYSlotLive   = "live"   // a daemon holds the slot: reattach to it
	localPTYSlotGone   = "gone"   // no daemon and not closed (reboot): start the slot again
	localPTYSlotClosed = "closed" // explicitly closed: never start it again
)

// runLocalPTY is the `local-pty` entry point the app runs for a persistent
// surface: attach (the surface's child), close, status (restore asks it
// whether the daemon survived) and sweep (ends slots no surface owns).
// attach exits with the session command's exit code when it finished.
func runLocalPTY(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	verbs := map[string]bool{"attach": true, "close": true, "status": true, "sweep": true}
	if len(args) == 0 || !verbs[args[0]] {
		fmt.Fprintln(stderr, "local-pty requires attach, close, status or sweep")
		return 2
	}
	flags := flag.NewFlagSet("local-pty "+args[0], flag.ContinueOnError)
	flags.SetOutput(stderr)
	root := flags.String("state-dir", "", "absolute directory for private local daemon state")
	var slot, command, keep string
	var requireExisting bool
	var before int64
	if args[0] == "sweep" {
		flags.StringVar(&keep, "keep", "", "comma-separated slots that live surfaces own")
		flags.Int64Var(&before, "before", 0, "unix seconds: only slots started earlier are swept")
	} else {
		flags.StringVar(&slot, "slot", "", "stable local surface identifier")
	}
	if args[0] == "attach" {
		flags.StringVar(&command, "command", "", "startup command for a new session")
		flags.BoolVar(&requireExisting, "existing", false, "reattach without starting a replacement")
	}
	if flags.Parse(args[1:]) != nil || len(flags.Args()) != 0 || !filepath.IsAbs(*root) ||
		(args[0] == "sweep" && before <= 0) {
		fmt.Fprintln(stderr, "local-pty requires an absolute --state-dir and a --slot (sweep: --before)")
		return 2
	}
	stableSlot := ""
	if args[0] != "sweep" {
		var err error
		if stableSlot, err = validatePersistentDaemonSlot(slot); err != nil {
			fmt.Fprintln(stderr, err)
			return 2
		}
	}
	// This CLI process and its daemon child share the local state root. Stdio
	// and SSH invocations continue to use their existing remote defaults.
	stateDirectory := filepath.Clean(*root)
	if err := ensurePrivateDaemonLeafDirectory(stateDirectory); err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	// The daemon derives its socket name from the state path. Foundation can
	// spell the same macOS directory as /tmp while a CLI caller uses /private/tmp.
	stateDirectory, err := filepath.EvalSymlinks(stateDirectory)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	if err := os.Setenv("CMUX_REMOTE_DAEMON_ROOT", stateDirectory); err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	if err := os.Setenv(localPTYProtocolEnv, localPTYProtocolVersion); err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	exitCode := 0
	switch args[0] {
	case "close":
		err = closeLocalPTY(stableSlot)
	case "status":
		var state string
		if state, err = localPTYSlotState(stableSlot); err == nil {
			fmt.Fprintln(stdout, state)
		}
	case "sweep":
		err = sweepLocalPTY(stateDirectory, splitLocalPTYSlots(keep), time.Unix(before, 0), stdout, stderr)
	default:
		exitCode, err = attachLocalPTY(stableSlot, command, requireExisting, stdin, stdout, stderr)
	}
	if err != nil {
		fmt.Fprintf(stderr, "local-pty %s: %v\n", args[0], err)
		return 1
	}
	return exitCode
}

// splitLocalPTYSlots parses the sweep's --keep list into a set.
func splitLocalPTYSlots(list string) map[string]bool {
	slots := map[string]bool{}
	for _, slot := range strings.Split(list, ",") {
		if slot = strings.TrimSpace(slot); slot != "" {
			slots[slot] = true
		}
	}
	return slots
}

// localPTYSlotState says whether a slot's daemon is alive, under the slot's
// control lock so no attachment is half-way through starting one. A live
// daemon holds daemon.lock for its whole life; after a reboot nothing does.
// It never creates the slot directory.
func localPTYSlotState(slot string) (string, error) {
	paths, err := persistentDaemonPathsForSlot(slot)
	if err != nil {
		return "", err
	}
	if _, err := os.Lstat(paths.root); errors.Is(err, os.ErrNotExist) {
		return localPTYSlotGone, nil
	} else if err != nil {
		return "", err
	}
	paths, lock, err := lockLocalPTY(slot)
	if err != nil {
		return "", err
	}
	defer lock.Close()
	if _, err := os.Lstat(filepath.Join(paths.root, "closed")); err == nil {
		return localPTYSlotClosed, nil
	} else if !errors.Is(err, os.ErrNotExist) {
		return "", err
	}
	held, err := localPTYDaemonLockHeld(paths.lockFile)
	if err != nil || !held {
		return localPTYSlotGone, err
	}
	return localPTYSlotLive, nil
}

// localPTYDaemonLockHeld probes daemon.lock without blocking. A shared probe
// cannot be granted while the daemon holds its exclusive lock.
func localPTYDaemonLockHeld(lockPath string) (bool, error) {
	fd, err := syscall.Open(lockPath, syscall.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_CLOEXEC, 0)
	if errors.Is(err, syscall.ENOENT) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	defer syscall.Close(fd)
	err = syscall.Flock(fd, syscall.LOCK_SH|syscall.LOCK_NB)
	if errors.Is(err, syscall.EWOULDBLOCK) || errors.Is(err, syscall.EAGAIN) {
		return true, nil
	}
	if err != nil {
		return false, err
	}
	return false, syscall.Flock(fd, syscall.LOCK_UN)
}

// sweepLocalPTY ends the slots no live surface owns: an orphan (its workspace
// was not restored) is closed, which reaps its daemon and agent, and its
// state is removed; an already closed slot is removed. Only slots started
// before `before` are touched, so a surface created while the app computed
// `keep` is never swept. Prints one "<slot> <outcome>" line per slot; one
// failed slot does not stop the others. Time O(S) for S slot folders.
func sweepLocalPTY(stateDirectory string, keep map[string]bool, before time.Time, stdout, stderr io.Writer) error {
	base := filepath.Join(stateDirectory, localPTYProtocolVersion)
	entries, err := os.ReadDir(base)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	failed := 0
	for _, entry := range entries {
		slot := entry.Name()
		if keep[slot] || !entry.IsDir() {
			continue
		}
		if _, err := validatePersistentDaemonSlot(slot); err != nil {
			continue
		}
		outcome, err := sweepLocalPTYSlot(slot, filepath.Join(base, slot), before)
		if err != nil {
			failed++
			fmt.Fprintf(stderr, "local-pty sweep %s: %v\n", slot, err)
			continue
		}
		fmt.Fprintf(stdout, "%s %s\n", slot, outcome)
	}
	if failed != 0 {
		return fmt.Errorf("%d slot(s) could not be swept", failed)
	}
	return nil
}

// sweepLocalPTYSlot closes and removes one unowned slot. The slot's start
// time is the mtime of its control lock, which is created by the first
// attachment and never written.
func sweepLocalPTYSlot(slot, root string, before time.Time) (string, error) {
	started, err := os.Lstat(filepath.Join(root, "local-control.lock"))
	if errors.Is(err, os.ErrNotExist) {
		started, err = os.Lstat(root)
	}
	if err != nil {
		return "", err
	}
	if !started.ModTime().Before(before) {
		return "kept-recent", nil
	}
	paths, lock, err := lockLocalPTY(slot)
	if err != nil {
		return "", err
	}
	defer lock.Close()
	outcome := "removed-closed"
	closed, err := os.Lstat(filepath.Join(paths.root, "closed"))
	if err == nil && !closed.ModTime().Before(before) {
		// Closed during this app run: keep its fence until the next sweep.
		return "kept-recent", nil
	}
	if errors.Is(err, os.ErrNotExist) {
		// Fence the slot first: an attachment that waited on this lock sees
		// the marker until the folder is gone, and stop reaps the agent.
		marker, err := os.OpenFile(filepath.Join(paths.root, "closed"), os.O_CREATE|os.O_EXCL, 0o600)
		if err != nil {
			return "", err
		}
		if err := marker.Close(); err != nil {
			return "", err
		}
		if err := stopPersistentDaemon(slot); err != nil {
			return "", err
		}
		outcome = "closed-orphan"
	} else if err != nil {
		return "", err
	}
	return outcome, os.RemoveAll(paths.root)
}

func connectLocalPTY(slot string, requireExisting bool, stderr io.Writer) (net.Conn, error) {
	paths, lock, err := lockLocalPTY(slot)
	if err != nil {
		return nil, err
	}
	defer lock.Close()
	if _, err := os.Lstat(filepath.Join(paths.root, "closed")); err == nil {
		return nil, errors.New("the local terminal was closed")
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	if !requireExisting {
		return connectPersistentDaemon(slot, 0, stderr)
	}
	paths, exists, err := existingPersistentDaemonPathsForSlot(slot)
	if err != nil {
		return nil, err
	}
	if !exists {
		return nil, errors.New("the local terminal no longer exists")
	}
	token, err := readPersistentDaemonTokenFile(paths.tokenFile)
	if errors.Is(err, os.ErrNotExist) {
		return nil, errors.New("the local terminal no longer exists")
	}
	if err != nil {
		return nil, err
	}
	return connectPersistentDaemonAttachment(paths.socket, token, stderr)
}

// A close and the launch of a daemon for the same surface share this lock.
// Retaining an empty marker prevents a late initial attachment from recreating
// a closed slot, including when close executes before Ghostty starts its child.
func lockLocalPTY(slot string) (persistentDaemonPaths, *os.File, error) {
	paths, err := persistentDaemonPathsForSlot(slot)
	if err != nil {
		return paths, nil, err
	}
	if err := ensurePrivateDaemonLeafDirectory(paths.root); err != nil {
		return paths, nil, err
	}
	fd, err := syscall.Open(filepath.Join(paths.root, "local-control.lock"),
		syscall.O_RDWR|syscall.O_CREAT|syscall.O_NOFOLLOW|syscall.O_CLOEXEC, 0o600)
	if err != nil {
		return paths, nil, err
	}
	lock := os.NewFile(uintptr(fd), "local-control.lock")
	if err := syscall.Flock(fd, syscall.LOCK_EX); err != nil {
		_ = lock.Close()
		return paths, nil, err
	}
	return paths, lock, nil
}

func closeLocalPTY(slot string) error {
	paths, lock, err := lockLocalPTY(slot)
	if err != nil {
		return err
	}
	defer lock.Close()
	marker, err := os.OpenFile(filepath.Join(paths.root, "closed"), os.O_CREATE|os.O_EXCL, 0o600)
	if err == nil {
		if err := marker.Close(); err != nil {
			return err
		}
	} else if !errors.Is(err, os.ErrExist) {
		return err
	}
	return stopPersistentDaemon(slot)
}

type localPTYFrame struct {
	ID              int       `json:"id"`
	OK              bool      `json:"ok"`
	Error           *rpcError `json:"error"`
	Event           string    `json:"event"`
	SessionID       string    `json:"session_id"`
	AttachmentID    string    `json:"attachment_id"`
	AttachmentToken string    `json:"attachment_token"`
	Data            []byte    `json:"data_base64"`
	ExitCode        *int      `json:"exit_code"`
}

// attachLocalPTY relays the surface's terminal to the slot's session and
// returns the session command's exit code when the command finished (0 when
// the attachment ended first), so the surface sees the agent's own status.
func attachLocalPTY(slot, command string, requireExisting bool, stdin io.Reader, stdout, stderr io.Writer) (int, error) {
	exitCode := 0
	err := relayLocalPTY(slot, command, requireExisting, stdin, stdout, stderr, &exitCode)
	return exitCode, err
}

func relayLocalPTY(slot, command string, requireExisting bool, stdin io.Reader, stdout, stderr io.Writer, exitCode *int) error {
	conn, err := connectLocalPTY(slot, requireExisting, stderr)
	if err != nil {
		return err
	}
	defer conn.Close()
	attachment, err := newPersistentDaemonBridgeLeaseID()
	if err != nil {
		return err
	}
	cols, rows, tty := localPTYSize(stdin)
	restore, err := rawLocalPTY(tty)
	if err != nil {
		return err
	}
	defer restore()
	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGHUP, syscall.SIGTERM, syscall.SIGINT)
	defer cancel()
	go func() {
		<-ctx.Done()
		_ = conn.Close()
	}()

	// The transport owns its original login-shell environment and working
	// directory. Clear the remote transport marker before invoking the same
	// local shell or supplied workspace command.
	if strings.TrimSpace(command) == "" {
		command = `exec "${SHELL:-/bin/sh}" -l`
	}
	if requireExisting {
		command = ""
	} else {
		command = "unset CMUX_REMOTE_TRANSPORT CMUX_REMOTE_DAEMON_ROOT " + localPTYProtocolEnv + "\n" + command
	}
	codec := json.NewEncoder(conn)
	_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
	if err := codec.Encode(map[string]any{"id": 1, "method": "pty.attach", "params": map[string]any{
		"session_id": slot, "attachment_id": attachment, "client_attachment_token": attachment,
		"cols": cols, "rows": rows, "require_existing": requireExisting, "command": command,
	}}); err != nil {
		return err
	}
	decoder := json.NewDecoder(conn)
	inputFailure := make(chan error, 1)
	for {
		var frame localPTYFrame
		if err := decoder.Decode(&frame); err != nil {
			select {
			case failure := <-inputFailure:
				return failure
			default:
			}
			if ctx.Err() != nil || errors.Is(err, net.ErrClosed) {
				return nil
			}
			return err
		}
		if frame.ID != 0 {
			if !frame.OK {
				if frame.Error != nil {
					return fmt.Errorf("%s: %s", frame.Error.Code, frame.Error.Message)
				}
				return errors.New("local terminal request failed")
			}
			if frame.ID == 1 {
				_ = conn.SetDeadline(time.Time{})
				go writeLocalPTYInput(ctx, conn, codec, slot, attachment, stdin, tty, inputFailure)
			}
			continue
		}
		if frame.SessionID != slot || frame.AttachmentID != attachment || frame.AttachmentToken != attachment {
			continue
		}
		switch frame.Event {
		case "pty.data":
			if _, err := stdout.Write(frame.Data); err != nil {
				return err
			}
		case "pty.exit":
			if frame.ExitCode != nil {
				*exitCode = *frame.ExitCode
			}
			return nil
		}
	}
}

func writeLocalPTYInput(ctx context.Context, conn net.Conn, codec *json.Encoder, slot, attachment string, stdin io.Reader, tty *os.File, failure chan<- error) {
	defer conn.Close()
	chunks := make(chan []byte)
	go func() {
		defer close(chunks)
		buffer := make([]byte, 4096)
		for {
			n, err := stdin.Read(buffer)
			if n != 0 {
				select {
				case chunks <- append([]byte(nil), buffer[:n]...):
				case <-ctx.Done():
					return
				}
			}
			if err != nil {
				return
			}
		}
	}()
	winsize := make(chan os.Signal, 1)
	if tty != nil {
		signal.Notify(winsize, syscall.SIGWINCH)
		defer signal.Stop(winsize)
	}
	id := 1
	for {
		method := "pty.write"
		params := map[string]any{"session_id": slot, "attachment_id": attachment, "client_attachment_token": attachment}
		select {
		case <-ctx.Done():
			return
		case bytes, ok := <-chunks:
			if !ok {
				return
			}
			params["data_base64"] = bytes
		case <-winsize:
			method = "pty.resize"
			cols, rows, _ := localPTYSize(tty)
			params["cols"], params["rows"] = cols, rows
		}
		id++
		_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
		if err := codec.Encode(map[string]any{"id": id, "method": method, "params": params}); err != nil {
			failure <- err
			return
		}
	}
}

func localPTYSize(stdin io.Reader) (cols, rows int, tty *os.File) {
	if file, ok := stdin.(*os.File); ok {
		if size, err := pty.GetsizeFull(file); err == nil {
			if size.Cols != 0 && size.Rows != 0 {
				return int(size.Cols), int(size.Rows), file
			}
			return 80, 24, file
		}
	}
	return 80, 24, nil
}

func rawLocalPTY(tty *os.File) (func(), error) {
	if tty == nil {
		return func() {}, nil
	}
	read := exec.Command("/bin/stty", "-g")
	read.Stdin = tty
	previous, err := read.Output()
	if err != nil {
		return nil, err
	}
	raw := exec.Command("/bin/stty", "raw", "-echo")
	raw.Stdin = tty
	if err := raw.Run(); err != nil {
		return nil, err
	}
	return func() {
		reset := exec.Command("/bin/stty", strings.TrimSpace(string(previous)))
		reset.Stdin = tty
		_ = reset.Run()
	}, nil
}
