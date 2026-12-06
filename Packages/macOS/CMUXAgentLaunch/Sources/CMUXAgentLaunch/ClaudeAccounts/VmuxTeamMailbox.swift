import Foundation

// Team commands (6 Dec 2026): one delivery path and one read mark per seat. Every message to a
// seat is a line appended to `seats/<SEAT>/MAILBOX.md`; `cmux team deliver` types one line that
// points at the lines not delivered yet, and moves the seat's mark (`seats/<SEAT>/.delivered`,
// the count of lines delivered) only once that typed line is proven submitted. A line delivered
// once is never typed again, whoever asks for the delivery (a ledger wake, a send, a sweep).
// Counter-example it closes (VMUX-LEAD, 6 Dec 12:49 and 12:55Z): the scripts' ledger waker did
// not move the sweep's mark, so the sweep typed the same lines a minute later. Pure: O(text).

/// Read marks and the line that delivers a mailbox's new lines.
public enum VmuxTeamMailbox {
    /// The number of lines in a mailbox's text; a last line without its break counts.
    public static func lineCount(_ text: String) -> Int {
        let breaks = text.utf8.reduce(0) { $0 + ($1 == UInt8(ascii: "\n") ? 1 : 0) }
        return breaks + (text.isEmpty || text.hasSuffix("\n") ? 0 : 1)
    }

    /// The mark stored in a `.delivered` file: lines already delivered; 0 when absent or bad.
    public static func mark(_ stored: String?) -> Int {
        Int(stored?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").map { max(0, $0) } ?? 0
    }

    /// The 1-based lines not delivered yet, nil when there are none. A mark past the end (the
    /// mailbox was cut or replaced) delivers the whole mailbox again rather than nothing.
    public static func pending(lineCount: Int, delivered: Int) -> ClosedRange<Int>? {
        guard lineCount > 0 else { return nil }
        let first = delivered > lineCount ? 1 : delivered + 1
        return first <= lineCount ? first...lineCount : nil
    }

    /// The one line typed into the seat: who it is, which lines to read, and a tag that makes
    /// the line unique so its submit proof cannot match an earlier delivery.
    public static func deliveryLine(seat: String, mailbox: String, lines: ClosedRange<Int>, tag: String) -> String {
        let which = lines.count == 1 ? "line \(lines.lowerBound)" : "lines \(lines.lowerBound) through \(lines.upperBound)"
        return "You are \(seat). Read \(which) of \(mailbox). [\(tag)]"
    }
}
