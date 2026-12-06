/// Context window size of Claude models, to express a session's prompt size as a share of it.
public struct ContextWindowSizes: Sendable {
    /// Model families served with a 1M-token window at standard rates.
    private static let millionTokenPrefixes = [
        "claude-fable-5", "claude-mythos-5", "claude-opus-5", "claude-sonnet-5",
        "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6", "claude-sonnet-4-6",
    ]

    /// Creates the lookup.
    public init() {}

    /// Tokens the model's context holds: 1M for the families above or any id marked `[1m]`, 200K otherwise.
    public func tokens(forModel model: String) -> Int {
        if model.contains("[1m]") || Self.millionTokenPrefixes.contains(where: model.hasPrefix) {
            return 1_000_000
        }
        return 200_000
    }

    /// Share of the window in use, from 0 to 1.
    public func usage(promptTokens: Int, model: String) -> Double {
        min(1, Double(max(0, promptTokens)) / Double(tokens(forModel: model)))
    }
}
