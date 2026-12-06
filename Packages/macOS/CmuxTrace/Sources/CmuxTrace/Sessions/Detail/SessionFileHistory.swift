/// Every edit a session made to one file, oldest first, for the dashboard's Files tab.
///
/// Bounded: the newest ``SessionDetailReader/maxFileEdits`` edits and ``SessionDetailReader/maxFileDiffLines``
/// diff lines are kept; older edits are only counted in ``droppedEdits``.
public struct SessionFileHistory: Sendable, Hashable {
    /// Absolute path of the file.
    public let path: String
    /// Edits, oldest first; an edit whose time is unknown counts as the oldest.
    public let edits: [SessionFileEdit]
    /// Older edits left out to stay within the limits.
    public let droppedEdits: Int

    /// Creates a history.
    public init(path: String, edits: [SessionFileEdit], droppedEdits: Int) {
        self.path = path
        self.edits = edits
        self.droppedEdits = droppedEdits
    }
}
