/// The judged outcome of one pool item's session.
public struct SessionVerdict: Sendable, Hashable {
    /// Outcome kinds; raw values are those stored in run files.
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case success
        case failed
        case needsInput = "needs-input"
    }

    /// Outcome.
    public let kind: Kind
    /// The judge's sentence, or why the item could not be judged.
    public let detail: String

    /// Creates a verdict.
    /// - Parameters:
    ///   - kind: Outcome.
    ///   - detail: Explanation.
    public init(kind: Kind, detail: String) {
        self.kind = kind
        self.detail = detail
    }
}
