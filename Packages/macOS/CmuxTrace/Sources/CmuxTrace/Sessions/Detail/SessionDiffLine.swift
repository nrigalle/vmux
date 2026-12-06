/// One line of a recorded edit, as the Files tab draws it.
public struct SessionDiffLine: Sendable, Hashable {
    /// What the edit did to the line.
    public enum Kind: String, Sendable, Hashable {
        /// Kept: the line is there before and after the edit.
        case context
        /// The edit added the line.
        case added
        /// The edit removed the line.
        case removed
    }

    /// What the edit did to the line.
    public let kind: Kind
    /// The line's text, without its newline.
    public let text: String
    /// Line number in the file before the edit; nil for an added line, and whenever the transcript does not tell it.
    public let oldNumber: Int?
    /// Line number in the file after the edit; nil for a removed line, and whenever the transcript does not tell it.
    public let newNumber: Int?

    /// Creates a line.
    public init(kind: Kind, text: String, oldNumber: Int?, newNumber: Int?) {
        self.kind = kind
        self.text = text
        self.oldNumber = oldNumber
        self.newNumber = newNumber
    }
}
