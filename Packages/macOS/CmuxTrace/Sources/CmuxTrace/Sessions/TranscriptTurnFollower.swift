public import Foundation

/// Follows one Claude transcript as it grows, to learn when a turn ends and what the assistant said last.
///
/// Only lines appended since the previous poll are read. A turn ends at a main-conversation assistant
/// line whose `stop_reason` closes the turn (`tool_use` and `pause_turn` do not) and whose timestamp is
/// not before the caller's `since`, so a resumed session's old turns never count as a new one.
public struct TranscriptTurnFollower: Sendable {
    /// Stop reasons that hand control back to the user.
    static let turnEndingStopReasons: Set<String> = [
        "end_turn", "stop_sequence", "max_tokens", "refusal", "model_context_window_exceeded",
    ]

    /// Transcript being followed.
    public let path: String
    /// Text of the latest assistant line at or after the last `since`, from all lines read so far.
    public private(set) var lastAssistantText: String?
    private var offset: UInt64 = 0
    private let reader = JSONLReader()
    private let timestamps = TimestampParser()

    /// Creates a follower that has read nothing yet.
    public init(path: String) {
        self.path = path
    }

    /// Reads appended lines and reports whether one of them ended a turn at or after `since`.
    ///
    /// A missing file reads as no change; a file that shrank or was replaced is read again from the start.
    public mutating func poll(since: Date) -> Bool {
        guard let stamp = FileStamp(path: path) else { return false }
        if stamp.size < offset { offset = 0 }
        guard stamp.size > offset else { return false }
        let decoder = JSONDecoder()
        var ended = false
        var latestText = lastAssistantText
        let needle = ByteNeedle(#""type":"assistant""#)
        let outcome = try? reader.forEachLine(path: path, from: offset, to: stamp.size) { line in
            guard needle.occurs(in: line), let base = line.baseAddress else { return }
            let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
            guard let record = try? decoder.decode(TurnRecord.self, from: data), record.type == "assistant", !record.isSidechain,
                  (record.timestamp.flatMap(timestamps.date(from:)) ?? .distantPast) >= since
            else { return }
            if let text = record.lastText { latestText = text }
            if let reason = record.stopReason, Self.turnEndingStopReasons.contains(reason) { ended = true }
        }
        if let outcome { offset = outcome.resumeOffset }
        lastAssistantText = latestText
        return ended
    }
}
