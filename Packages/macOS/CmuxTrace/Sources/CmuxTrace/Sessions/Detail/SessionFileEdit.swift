public import Foundation

/// One recorded change to a file: a tool call and the hunks of what it did.
///
/// A recorded edit, not a net diff: a failed call is kept and flagged, and several edits of the same
/// lines each show their own hunks.
public struct SessionFileEdit: Sendable, Hashable, Identifiable {
    /// Position among the file's edits in the session, from 1, stable across reads of the same transcripts.
    public let number: Int
    /// When the call was made, nil when its line had no time.
    public let date: Date?
    /// Tool that made the change, such as `Edit`, `MultiEdit`, `Write`, `NotebookEdit` or `apply_patch`.
    public let tool: String
    /// The agent that made the change, as the transcript names it (a Claude subagent's type); nil for
    /// the session's own agent and whenever the transcript does not say.
    public let provenance: String?
    /// Whether the call's result was an error: a failed attempt, not a change the file received.
    public let failed: Bool
    /// Lines the edit added.
    public let linesAdded: Int
    /// Lines the edit removed.
    public let linesRemoved: Int
    /// The edit's hunks, in file order when the transcript tells it.
    public let hunks: [SessionDiffHunk]

    /// The edit's ``number``.
    public var id: Int { number }

    /// Creates an edit.
    public init(
        number: Int,
        date: Date?,
        tool: String,
        provenance: String?,
        failed: Bool,
        linesAdded: Int,
        linesRemoved: Int,
        hunks: [SessionDiffHunk]
    ) {
        self.number = number
        self.date = date
        self.tool = tool
        self.provenance = provenance
        self.failed = failed
        self.linesAdded = linesAdded
        self.linesRemoved = linesRemoved
        self.hunks = hunks
    }
}
