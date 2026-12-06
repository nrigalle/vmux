/// Follows one Claude transcript while its agent writes it: each call reads only the complete lines
/// added since the previous one and says whether they end the turn being waited for.
///
/// Memory stays bounded by the lines added between two calls; a transcript that does not exist yet,
/// or is briefly unreadable, reads as no turn end.
public actor WorkflowTranscriptFollower: WorkflowTurnSource {
    private let path: String
    private let reader = JSONLReader()
    private var offset: UInt64 = 0
    private var tracker = TranscriptTurnTracker()

    /// Creates a follower.
    /// - Parameters:
    ///   - path: The transcript, which may not exist yet.
    ///   - skipsExistingLines: Start at the file's current end, for a resumed session whose earlier
    ///     turns need not be read again.
    public init(path: String, skipsExistingLines: Bool = false) {
        self.path = path
        offset = skipsExistingLines ? FileStamp(path: path)?.size ?? 0 : 0
    }

    /// Whether a line written since the last call ends a turn that started at or after `sinceMs`.
    public func turnEnded(since sinceMs: Double) -> Bool {
        guard let size = FileStamp(path: path)?.size, size > offset else { return false }
        var lines: [String] = []
        guard let outcome = try? reader.forEachLine(path: path, from: offset, to: size, { line in
            lines.append(String(decoding: line, as: UTF8.self))
        }) else { return false }
        offset = outcome.resumeOffset
        return tracker.consume(lines, since: sinceMs)
    }

    /// The assistant's latest text among the lines read so far, empty when it wrote none.
    public var lastAssistantText: String {
        tracker.lastAssistantText
    }

    public func transcriptSize() -> UInt64? {
        FileStamp(path: path)?.size
    }
}
