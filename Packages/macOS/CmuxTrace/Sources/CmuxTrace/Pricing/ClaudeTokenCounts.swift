/// Billable token counts of one or more Claude responses.
public struct ClaudeTokenCounts: Sendable, Hashable, Codable {
    /// Uncached input tokens.
    public var input: Int
    /// Output tokens, thinking included.
    public var output: Int
    /// Tokens read from the prompt cache.
    public var cacheRead: Int
    /// Tokens written to the 5-minute prompt cache.
    public var cacheWrite5m: Int
    /// Tokens written to the 1-hour prompt cache.
    public var cacheWrite1h: Int
    /// Server-side web searches, billed per request.
    public var webSearchRequests: Int

    /// Creates counts; negatives are clamped to zero.
    /// - Parameters:
    ///   - input: Uncached input tokens.
    ///   - output: Output tokens.
    ///   - cacheRead: Cache hit tokens.
    ///   - cacheWrite5m: 5-minute cache write tokens.
    ///   - cacheWrite1h: 1-hour cache write tokens.
    ///   - webSearchRequests: Web search requests.
    public init(
        input: Int = 0,
        output: Int = 0,
        cacheRead: Int = 0,
        cacheWrite5m: Int = 0,
        cacheWrite1h: Int = 0,
        webSearchRequests: Int = 0
    ) {
        self.input = max(0, input)
        self.output = max(0, output)
        self.cacheRead = max(0, cacheRead)
        self.cacheWrite5m = max(0, cacheWrite5m)
        self.cacheWrite1h = max(0, cacheWrite1h)
        self.webSearchRequests = max(0, webSearchRequests)
    }

    /// All input the requests sent, cached or not.
    public var promptTokens: Int { input + cacheRead + cacheWrite5m + cacheWrite1h }

    /// Whether nothing billable was recorded.
    public var isEmpty: Bool { promptTokens == 0 && output == 0 && webSearchRequests == 0 }

    /// Component-wise maximum, used to merge repeated records of one streamed response.
    public func merged(with other: ClaudeTokenCounts) -> ClaudeTokenCounts {
        ClaudeTokenCounts(
            input: max(input, other.input),
            output: max(output, other.output),
            cacheRead: max(cacheRead, other.cacheRead),
            cacheWrite5m: max(cacheWrite5m, other.cacheWrite5m),
            cacheWrite1h: max(cacheWrite1h, other.cacheWrite1h),
            webSearchRequests: max(webSearchRequests, other.webSearchRequests)
        )
    }

    /// Adds another set of counts.
    public static func += (lhs: inout ClaudeTokenCounts, rhs: ClaudeTokenCounts) {
        lhs.input += rhs.input
        lhs.output += rhs.output
        lhs.cacheRead += rhs.cacheRead
        lhs.cacheWrite5m += rhs.cacheWrite5m
        lhs.cacheWrite1h += rhs.cacheWrite1h
        lhs.webSearchRequests += rhs.webSearchRequests
    }
}
