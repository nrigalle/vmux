/// One hunk of a recorded edit: the lines it removed and added, with lines it kept around them.
public struct SessionDiffHunk: Sendable, Hashable {
    /// Lines, top to bottom; empty when ``isTooLarge``.
    public let lines: [SessionDiffLine]
    /// Whether the lines are a file's whole written content rather than a diff: a write whose earlier
    /// text the transcript does not show, or a file a patch created.
    public let isWrittenContent: Bool
    /// Whether the edit is too large to show with the others; its lines are left out.
    public let isTooLarge: Bool

    /// Creates a hunk.
    /// - Parameters:
    ///   - lines: Lines, top to bottom.
    ///   - isWrittenContent: Whether the lines are a whole written content rather than a diff.
    ///   - isTooLarge: Whether the edit's lines are left out for their size.
    public init(lines: [SessionDiffLine], isWrittenContent: Bool = false, isTooLarge: Bool = false) {
        self.lines = lines
        self.isWrittenContent = isWrittenContent
        self.isTooLarge = isTooLarge
    }
}
