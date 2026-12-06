/// Token counts from a Codex `token_count` record: one request, or a cumulative thread total.
public struct OpenAITokenUsage: Sendable, Hashable, Codable {
    /// Input tokens, cached ones included.
    public var input: Int
    /// The cached part of ``input``.
    public var cachedInput: Int
    /// Output tokens, reasoning included.
    public var output: Int

    /// Creates a usage value, clamping negatives to zero and ``cachedInput`` to ``input``.
    /// - Parameters:
    ///   - input: Input tokens, cached ones included.
    ///   - cachedInput: Cached input tokens.
    ///   - output: Output tokens.
    public init(input: Int, cachedInput: Int, output: Int) {
        self.input = max(0, input)
        self.cachedInput = min(max(0, cachedInput), self.input)
        self.output = max(0, output)
    }

    /// A value with every count at zero.
    public static let zero = OpenAITokenUsage(input: 0, cachedInput: 0, output: 0)

    /// Whether every count is zero.
    public var isZero: Bool { input == 0 && cachedInput == 0 && output == 0 }

    /// Component-wise difference, or nil when any component would go negative (a counter restart).
    public func subtracting(_ earlier: OpenAITokenUsage) -> OpenAITokenUsage? {
        guard input >= earlier.input, cachedInput >= earlier.cachedInput, output >= earlier.output else { return nil }
        return OpenAITokenUsage(input: input - earlier.input, cachedInput: cachedInput - earlier.cachedInput, output: output - earlier.output)
    }

    /// Adds another usage value.
    public static func += (lhs: inout OpenAITokenUsage, rhs: OpenAITokenUsage) {
        lhs = OpenAITokenUsage(
            input: lhs.input + rhs.input,
            cachedInput: lhs.cachedInput + rhs.cachedInput,
            output: lhs.output + rhs.output
        )
    }
}
