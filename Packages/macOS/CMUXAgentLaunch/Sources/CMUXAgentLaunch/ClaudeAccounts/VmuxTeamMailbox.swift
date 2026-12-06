import Foundation

// Team commands (6 Dec 2026): one delivery path and one read mark per seat, shared with the
// team scripts. Every message to a seat is a line appended to `seats/<SEAT>/MAILBOX.md`;
// `cmux team deliver` types one line that points at the lines not delivered yet, and moves the
// seat's mark only once that typed line is proven submitted. The mark is the scripts' own
// (`scripts/notify_due.py`, `scripts/mark_read.sh`): `state/ping-locks/<SEAT>.json` holds the
// confirmed position (`confirmed`: complete lines, byte offset, and the mailbox's device and
// inode), `state/read-mark/<SEAT>` exports its line count, and the lock file
// `state/ping-locks/<SEAT>` serializes every delivery of the seat. So a line delivered once is
// never typed again, whichever tool delivers (a ledger wake, a send, the sweep, a manual mark).
// Counter-example it closes (VMUX-LEAD, 6 Dec 12:49 and 12:55Z; TEAM-REVIEW 15:39Z): two
// delivery paths with two marks typed the same lines twice. Pure: O(bytes read).

/// Read marks and the line that delivers a mailbox's new lines.
public enum VmuxTeamMailbox {
    /// The number of lines in a mailbox's text; a last line without its break counts.
    public static func lineCount(_ text: String) -> Int {
        let breaks = text.utf8.reduce(0) { $0 + ($1 == UInt8(ascii: "\n") ? 1 : 0) }
        return breaks + (text.isEmpty || text.hasSuffix("\n") ? 0 : 1)
    }

    /// A count of complete mailbox lines and the byte offset just after the last of them, on
    /// one file (device, inode): the scripts' `notify_due.Position`, field for field.
    public struct Position: Equatable, Sendable {
        public var lines: Int
        public var inode: UInt64
        public var device: Int64
        public var offset: Int

        /// A position from explicit values.
        public init(lines: Int = 0, inode: UInt64 = 0, device: Int64 = 0, offset: Int = 0) {
            self.lines = lines
            self.inode = inode
            self.device = device
            self.offset = offset
        }

        /// Whether this position is on that file and its bytes still exist (a mailbox cut or
        /// replaced starts again from its first line, as the scripts do).
        public func belongs(device: Int64, inode: UInt64, size: Int) -> Bool {
            self.device == device && self.inode == inode && offset <= size
        }

        /// The JSON object the scripts store (`lines`, `inode`, `device`, `offset`).
        public var json: [String: Any] { ["lines": lines, "inode": inode, "device": device, "offset": offset] }

        /// A position from its stored JSON object; nil when a field is missing or not a number.
        public init?(json: Any?) {
            guard let object = json as? [String: Any], let lines = (object["lines"] as? NSNumber)?.intValue,
                  let inode = (object["inode"] as? NSNumber)?.uint64Value, let device = (object["device"] as? NSNumber)?.int64Value,
                  let offset = (object["offset"] as? NSNumber)?.intValue else { return nil }
            self.init(lines: lines, inode: inode, device: device, offset: offset)
        }
    }

    /// Where counting starts for the file as it is now: the stored position when it belongs to
    /// the file, else the file's first byte.
    public static func start(_ stored: Position?, device: Int64, inode: UInt64, size: Int) -> Position {
        if let stored, stored.belongs(device: device, inode: inode, size: size) { return stored }
        return Position(inode: inode, device: device)
    }

    /// `start` moved over `bytes` (the file's bytes from `start.offset`): only complete lines
    /// count, so a line still being written is never delivered half. O(bytes).
    public static func advance(_ start: Position, over bytes: some Collection<UInt8>) -> Position {
        var end = start
        var read = start.offset
        for byte in bytes {
            read += 1
            if byte == UInt8(ascii: "\n") {
                end.lines += 1
                end.offset = read
            }
        }
        return end
    }

    /// The 1-based lines between two positions of one file, nil when there are none.
    public static func pending(from start: Position, to end: Position) -> ClosedRange<Int>? {
        end.lines > start.lines ? (start.lines + 1)...end.lines : nil
    }

    /// The one line typed into the seat: who it is, which lines to read, and a tag that makes
    /// the line unique so its submit proof cannot match an earlier delivery.
    public static func deliveryLine(seat: String, mailbox: String, lines: ClosedRange<Int>, tag: String) -> String {
        let which = lines.count == 1 ? "line \(lines.lowerBound)" : "lines \(lines.lowerBound) through \(lines.upperBound)"
        return "You are \(seat). Read \(which) of \(mailbox). [\(tag)]"
    }

    // MARK: The scripts' checkpoint (`state/ping-locks/<SEAT>.json`)

    /// The confirmed position of a checkpoint; nil when it has none.
    public static func confirmed(in checkpoint: [String: Any]) -> Position? {
        Position(json: checkpoint["confirmed"])
    }

    /// A wake the sweep typed but has not confirmed yet: its words and the position it covers.
    public static func pendingAttempt(in checkpoint: [String: Any]) -> (words: String, surface: String, end: Position)? {
        guard let attempt = checkpoint["attempt"] as? [String: Any], let words = attempt["words"] as? String,
              let end = Position(json: attempt["end"]) else { return nil }
        return (words, (attempt["surface"] as? String) ?? "", end)
    }

    /// The checkpoint after a proven delivery through `end`: confirmed there, no attempt in
    /// flight, no failure streak, the attempt time kept for the sweep's rate limit. Only the
    /// scripts' own keys are written (their loader takes no other).
    public static func confirming(_ checkpoint: [String: Any], at end: Position, now: Int) -> [String: Any] {
        var next = known(checkpoint)
        next["confirmed"] = end.json
        next["attempt"] = NSNull()
        next["failures"] = 0
        next["last_attempt"] = now
        return next
    }

    /// The checkpoint after a delivery that was not proven: one more failure, the attempt
    /// time set (the watch then waits before it types again), the confirmed position kept.
    public static func failing(_ checkpoint: [String: Any], now: Int) -> [String: Any] {
        var next = known(checkpoint)
        next["failures"] = ((checkpoint["failures"] as? NSNumber)?.intValue ?? 0) + 1
        next["last_attempt"] = now
        if next["confirmed"] == nil { next["confirmed"] = Position().json }
        if next["attempt"] == nil { next["attempt"] = NSNull() }
        return next
    }

    /// The keys `notify_due.Delivery.load` accepts; any other would make it fail.
    static let keys: Set<String> = ["failures", "last_attempt", "last_blocker", "attempt", "confirmed"]

    /// The checkpoint without keys the scripts' loader does not know.
    static func known(_ checkpoint: [String: Any]) -> [String: Any] {
        checkpoint.filter { keys.contains($0.key) }
    }
}
