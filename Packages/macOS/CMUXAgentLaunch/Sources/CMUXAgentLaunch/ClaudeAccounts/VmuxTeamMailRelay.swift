import Darwin
import Foundation

// Mail of an attached team (`cmux team attach`, 7 Dec 2026). A folder team's seat gets its mail
// as lines its scripts append to `seats/<SEAT>/MAILBOX.md` (notify.sh, ledger.sh); three typing
// paths then wake the pane: the sweep (mail_sweep.py, or the tower's), the ledger waker
// (ledger_wake.py, right after a ledger event) and nothing else. The relay delivers the same
// lines through the app's message journal instead (the seat's own hooks: a wake when its Claude
// is idle, else with its next prompt), so once the lead retires the typing paths nothing is
// typed. While they still run, each line is delivered once, by one path, because the relay
// uses the scripts' own read mark and locks:
// - the seat's delivery lock `state/ping-locks/<SEAT>` (non-blocking: the sweep holds it while
//   it types; the relay then waits for the next tick);
// - the ledger waker's lock `state/ledger-wake-<SEAT>.lock` (held while a typed wake waits for
//   the pane): the relay waits too, and lines older than that waker's last SUBMITTED wake
//   (`state/ledger-wakes.log`) count as delivered, so they are confirmed without a message;
// - the checkpoint `state/ping-locks/<SEAT>.json` (confirmed position, attempt in flight): the
//   relay starts at the confirmed position, waits while a typed attempt is younger than
//   `staleAttempt`, and moves the confirmed position past what it delivered, which the sweep
//   then never types; `state/read-mark/<SEAT>` exports the line count, as the scripts do.
// A line is relayed only once the mailbox is `grace` seconds old, so a ledger waker started for
// it holds its lock first. Post first, then confirm: a crash between them repeats a line, never
// loses one. Cost per seat and tick: one stat; a relay reads only the new bytes.
// The only folder files the relay writes are these marks of the scripts (as `cmux team send`
// already does for a named team); attach and detach write none.

/// The mailbox relay of one seat of an attached team.
public enum VmuxTeamMailRelay {
    /// Seconds a mailbox must be untouched before its new lines are relayed.
    public static let grace: Double = 10
    /// A typed attempt older than this is treated as dead: the relay takes its lines.
    public static let staleAttempt: Double = 600
    /// Characters of the newest lines quoted in the message (the pointer names them all).
    public static let quoted = 1_500
    /// The longest quoted line.
    public static let lineLimit = 400

    /// New lines to deliver.
    public struct Batch: Equatable, Sendable {
        public var seat: String
        public var mailbox: String
        /// 1-based mailbox lines.
        public var lines: ClosedRange<Int>
        /// The sender each line names (`HH:MM:SSZ from SEAT | ...`), one if they all agree, else "mailbox".
        public var sender: String
        /// The message body: the pointer the scripts type, then the newest lines verbatim.
        public var body: String
        /// The read mark once delivered.
        public var end: VmuxTeamMailbox.Position
    }

    /// What one relay pass did.
    public enum Outcome: Equatable, Sendable {
        /// No new line.
        case nothing
        /// The mailbox changed less than `grace` seconds ago: tried again next tick.
        case young
        /// Another path is delivering, or holds the seat: why. Tried again next tick.
        case busy(String)
        /// A typed ledger wake already covered these lines: the mark moved, no message.
        case covered(ClosedRange<Int>)
        /// Posted and confirmed.
        case delivered(Batch)
        /// The post failed: why; the mark did not move.
        case failed(String)
    }

    /// The scripts' files of a seat (under the team folder's `state/`).
    struct Files {
        let state: String
        let seat: String
        var lock: String { state + "/ping-locks/" + seat }
        var checkpoint: String { state + "/ping-locks/" + seat + ".json" }
        var readMark: String { state + "/read-mark/" + seat }
        var wakeLock: String { state + "/ledger-wake-" + seat + ".lock" }
        var wakeLog: String { state + "/ledger-wakes.log" }
    }

    /// One pass for `seat` of the folder team at `folder`: `post` gets the batch and returns
    /// nil once the journal holds it, else why not. `now` is epoch seconds.
    public static func relay(seat: String, folder: String, now: Double, post: (Batch) -> String?) -> Outcome {
        guard VmuxLedger.isSeatName(seat) else { return .nothing }
        let mailbox = folder + "/seats/" + seat + "/MAILBOX.md"
        var info = stat()
        guard stat(mailbox, &info) == 0, info.st_size > 0 else { return .nothing }
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        guard now - modified >= grace else { return .young }
        let files = Files(state: folder + "/state", seat: seat)
        guard (try? FileManager.default.createDirectory(atPath: files.state + "/ping-locks", withIntermediateDirectories: true)) != nil else { return .busy("cannot reach \(files.state)/ping-locks") }
        let lock = open(files.lock, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
        guard lock >= 0 else { return .busy("cannot open \(files.lock)") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return .busy("the sweep holds \(seat)'s delivery lock") }
        defer { flock(lock, LOCK_UN) }
        if waker(holds: files.wakeLock) { return .busy("a ledger wake of \(seat) waits for its pane") }
        let checkpoint = readCheckpoint(files.checkpoint)
        if let attempt = checkpoint["attempt"] as? [String: Any], !attempt.isEmpty,
           now - ((checkpoint["last_attempt"] as? NSNumber)?.doubleValue ?? 0) < staleAttempt {
            return .busy("a typed wake of \(seat) waits for its proof")
        }
        let start = VmuxTeamMailbox.start(VmuxTeamMailbox.confirmed(in: checkpoint), device: Int64(info.st_dev), inode: UInt64(info.st_ino), size: Int(info.st_size))
        guard let bytes = readBytes(mailbox, from: start.offset) else { return .busy("cannot read \(mailbox)") }
        let end = VmuxTeamMailbox.advance(start, over: bytes)
        guard let lines = VmuxTeamMailbox.pending(from: start, to: end) else { return .nothing }
        if let submitted = lastSubmitted(seat: seat, log: files.wakeLog), submitted > modified {
            confirm(checkpoint, at: end, files: files, now: now)
            return .covered(lines)
        }
        let text = String(decoding: bytes.prefix(end.offset - start.offset), as: UTF8.self)
        let batch = Batch(seat: seat, mailbox: mailbox, lines: lines, sender: sender(of: text), body: body(seat: seat, mailbox: mailbox, lines: lines, text: text), end: end)
        if let why = post(batch) { return .failed(why) }
        confirm(checkpoint, at: end, files: files, now: now)
        return .delivered(batch)
    }

    /// What a pass would read first: the mailbox's file, size and time, nil when it has none.
    /// A caller skips a seat whose signature did not change since a pass that settled it.
    public static func signature(seat: String, folder: String) -> String? {
        var info = stat()
        guard VmuxLedger.isSeatName(seat), stat(folder + "/seats/" + seat + "/MAILBOX.md", &info) == 0 else { return nil }
        return "\(info.st_dev):\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
    }

    // MARK: Pure parts

    /// The message body: the line the scripts type (`You are X. Read line N of ...`), then the
    /// newest lines verbatim, each cut at `lineLimit`, at most `quoted` characters in all; the
    /// lines left out are counted.
    public static func body(seat: String, mailbox: String, lines: ClosedRange<Int>, text: String) -> String {
        let pointer = VmuxTeamMailbox.deliveryLine(seat: seat, mailbox: mailbox, lines: lines, tag: "mailbox").replacingOccurrences(of: " [mailbox]", with: "")
        var kept: [String] = []
        var room = quoted
        let rows = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).filter { !$0.isEmpty }
        for row in rows.reversed() {
            let line = row.count > lineLimit ? String(row.prefix(lineLimit - 1)) + "…" : row
            guard line.count + 1 <= room else { break }
            kept.insert(line, at: 0)
            room -= line.count + 1
        }
        let left = rows.count - kept.count
        return ([pointer] + (left > 0 ? ["(\(left) earlier new line\(left == 1 ? "" : "s") in the file)"] : []) + kept).joined(separator: "\n")
    }

    /// The sender the lines name (`... from SEAT | ...`): one when they agree, else "mailbox".
    static func sender(of text: String) -> String {
        let names = Set(text.split(separator: "\n").compactMap { row -> String? in
            guard let from = row.range(of: " from "), let bar = row.range(of: " | ", range: from.upperBound..<row.endIndex) else { return nil }
            let name = String(row[from.upperBound..<bar.lowerBound])
            return VmuxLedger.isSeatName(name) ? name : nil
        })
        return names.count == 1 ? names.first ?? "mailbox" : "mailbox"
    }

    // MARK: The scripts' files

    /// Whether a ledger waker holds its lock now (a typed wake waits for the pane). The lock
    /// file is never created here; a missing one means no waker ever ran for the seat.
    static func waker(holds path: String) -> Bool {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return true }
        flock(descriptor, LOCK_UN)
        return false
    }

    /// The seat's checkpoint as the scripts stored it; empty when absent or unreadable.
    static func readCheckpoint(_ path: String) -> [String: Any] {
        guard let data = FileManager.default.contents(atPath: path),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    /// The bytes of a file from `offset` to its end (none at its end); nil when unreadable.
    static func readBytes(_ path: String, from offset: Int) -> [UInt8]? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(offset))
            // readToEnd gives nil, not empty data, at the end of the file.
            return Array(try handle.readToEnd() ?? Data())
        } catch {
            return nil
        }
    }

    /// The time (epoch seconds) of the seat's last SUBMITTED ledger wake, from the last 64 KiB
    /// of the waker's log (`time<TAB>seat<TAB>unit<TAB>event<TAB>outcome...`); nil when none.
    static func lastSubmitted(seat: String, log: String) -> Double? {
        guard let handle = FileHandle(forReadingAtPath: log) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 65_536 ? size - 65_536 : 0)
        let text = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
        let formatter = ISO8601DateFormatter()
        for row in text.split(separator: "\n").reversed() {
            let cells = row.split(separator: "\t", omittingEmptySubsequences: false)
            guard cells.count > 4, cells[1] == seat, cells[4] == "SUBMITTED" else { continue }
            return formatter.date(from: String(cells[0]))?.timeIntervalSince1970
        }
        return nil
    }

    /// Moves the scripts' read mark to `end` (checkpoint, then `read-mark/<SEAT>`), each by
    /// atomic rename, with only the keys their loader takes.
    static func confirm(_ checkpoint: [String: Any], at end: VmuxTeamMailbox.Position, files: Files, now: Double) {
        let next = VmuxTeamMailbox.confirming(checkpoint, at: end, now: Int(now))
        if let data = try? JSONSerialization.data(withJSONObject: next, options: [.sortedKeys]) {
            try? (data + Data("\n".utf8)).write(to: URL(fileURLWithPath: files.checkpoint), options: .atomic)
        }
        try? FileManager.default.createDirectory(atPath: files.state + "/read-mark", withIntermediateDirectories: true)
        try? Data("\(end.lines)\n".utf8).write(to: URL(fileURLWithPath: files.readMark), options: .atomic)
    }
}
