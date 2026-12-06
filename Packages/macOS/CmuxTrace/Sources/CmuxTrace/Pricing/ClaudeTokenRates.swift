/// Anthropic API prices for one Claude model and billing mode, in USD per million tokens.
public struct ClaudeTokenRates: Sendable, Hashable, Codable {
    /// Uncached input tokens.
    public let input: Double
    /// Output tokens, thinking included.
    public let output: Double
    /// Cache hits and refreshes.
    public let cacheRead: Double
    /// Writes to the 5-minute prompt cache.
    public let cacheWrite5m: Double
    /// Writes to the 1-hour prompt cache.
    public let cacheWrite1h: Double

    /// Creates a rate set.
    /// - Parameters:
    ///   - input: Uncached input price per million tokens.
    ///   - output: Output price per million tokens.
    ///   - cacheRead: Cache hit price per million tokens.
    ///   - cacheWrite5m: 5-minute cache write price per million tokens.
    ///   - cacheWrite1h: 1-hour cache write price per million tokens.
    public init(input: Double, output: Double, cacheRead: Double, cacheWrite5m: Double, cacheWrite1h: Double) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite5m = cacheWrite5m
        self.cacheWrite1h = cacheWrite1h
    }
}
