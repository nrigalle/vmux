/// OpenAI API prices for one model and context tier, in USD per million tokens.
public struct OpenAITokenRates: Sendable, Hashable, Codable {
    /// Uncached input tokens.
    public let input: Double
    /// Cached input tokens.
    public let cachedInput: Double
    /// Output tokens, reasoning included.
    public let output: Double

    /// Creates a rate set.
    /// - Parameters:
    ///   - input: Uncached input price per million tokens.
    ///   - cachedInput: Cached input price per million tokens.
    ///   - output: Output price per million tokens.
    public init(input: Double, cachedInput: Double, output: Double) {
        self.input = input
        self.cachedInput = cachedInput
        self.output = output
    }
}
