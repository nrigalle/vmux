/// Token counts summed over a session, in a shape common to Claude and Codex.
public struct TokenTotals: Sendable, Hashable, Codable {
    /// Input tokens billed at the uncached rate.
    public var uncachedInput: Int
    /// Input tokens served from a prompt cache.
    public var cachedInput: Int
    /// Tokens written to a prompt cache (Claude only).
    public var cacheWrite: Int
    /// Output tokens, reasoning and thinking included.
    public var output: Int

    /// Creates totals.
    /// - Parameters:
    ///   - uncachedInput: Uncached input tokens.
    ///   - cachedInput: Cached input tokens.
    ///   - cacheWrite: Cache write tokens.
    ///   - output: Output tokens.
    public init(uncachedInput: Int = 0, cachedInput: Int = 0, cacheWrite: Int = 0, output: Int = 0) {
        self.uncachedInput = uncachedInput
        self.cachedInput = cachedInput
        self.cacheWrite = cacheWrite
        self.output = output
    }

    /// Every token the model processed or produced.
    public var total: Int { uncachedInput + cachedInput + cacheWrite + output }

    /// Totals of Claude token counts.
    init(_ counts: ClaudeTokenCounts) {
        self.init(
            uncachedInput: counts.input,
            cachedInput: counts.cacheRead,
            cacheWrite: counts.cacheWrite5m + counts.cacheWrite1h,
            output: counts.output
        )
    }

    /// Totals of one or more OpenAI requests.
    init(_ usage: OpenAITokenUsage) {
        self.init(uncachedInput: usage.input - usage.cachedInput, cachedInput: usage.cachedInput, output: usage.output)
    }

    /// Adds another set of totals.
    public static func += (lhs: inout TokenTotals, rhs: TokenTotals) {
        lhs.uncachedInput += rhs.uncachedInput
        lhs.cachedInput += rhs.cachedInput
        lhs.cacheWrite += rhs.cacheWrite
        lhs.output += rhs.output
    }
}
