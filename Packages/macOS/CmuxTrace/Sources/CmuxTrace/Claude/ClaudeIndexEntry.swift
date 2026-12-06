/// An indexed Claude transcript and the session it bills to.
struct ClaudeIndexEntry: Sendable, Hashable, Codable {
    /// Session UUID: the file's own, or its parent's for a subagent transcript.
    let sessionID: String
    /// Whether the file is a subagent transcript of ``sessionID``.
    let isSubagent: Bool
    /// Fold state and read position.
    var file: IndexedFile<ClaudeTranscriptState>
}
