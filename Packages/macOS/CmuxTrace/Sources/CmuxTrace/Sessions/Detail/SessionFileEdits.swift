/// The edits a session made to one file.
public struct SessionFileEdits: Sendable, Hashable, Identifiable {
    /// Absolute path of the file.
    public let path: String
    /// Edit, write or patch calls on it.
    public let edits: Int
    /// Lines added.
    public let linesAdded: Int
    /// Lines removed.
    public let linesRemoved: Int

    public var id: String { path }

    /// Creates a file summary.
    public init(path: String, edits: Int, linesAdded: Int, linesRemoved: Int) {
        self.path = path
        self.edits = edits
        self.linesAdded = linesAdded
        self.linesRemoved = linesRemoved
    }
}
