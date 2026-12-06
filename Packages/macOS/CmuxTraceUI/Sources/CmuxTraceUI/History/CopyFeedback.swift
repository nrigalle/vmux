/// The brief confirmation a copy button shows after it is used.
enum CopyFeedback: Equatable {
    /// The conversation is on the pasteboard.
    case copied
    /// The session had no conversation to copy.
    case nothingToCopy

    /// How long the confirmation stays before the button returns to normal.
    static let displayDuration: Duration = .milliseconds(1_600)
}
