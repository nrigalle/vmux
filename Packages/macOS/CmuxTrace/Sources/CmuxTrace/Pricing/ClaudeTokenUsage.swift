/// One Claude API response's usage: its counts plus the modifiers that select a rate.
public struct ClaudeTokenUsage: Sendable, Hashable, Codable {
    /// Billing speed reported by `usage.speed`.
    public enum Speed: String, Sendable, Hashable, Codable {
        case standard
        case fast
        /// A value this app has no published rate for.
        case unrecognized
    }

    /// Inference location reported by `usage.inference_geo`.
    public enum InferenceGeo: String, Sendable, Hashable, Codable {
        /// Default routing: absent, `global` or `not_available`.
        case global
        /// US-only inference, billed at 1.1x on eligible models.
        case us
        /// A value this app has no published rate for.
        case unrecognized
    }

    /// Billable counts.
    public var counts: ClaudeTokenCounts
    /// Billing speed.
    public var speed: Speed
    /// Inference location.
    public var inferenceGeo: InferenceGeo

    /// Creates a usage record.
    /// - Parameters:
    ///   - counts: Billable counts.
    ///   - speed: Billing speed, standard when absent from the transcript.
    ///   - inferenceGeo: Inference location, global when absent from the transcript.
    public init(counts: ClaudeTokenCounts, speed: Speed = .standard, inferenceGeo: InferenceGeo = .global) {
        self.counts = counts
        self.speed = speed
        self.inferenceGeo = inferenceGeo
    }

    /// Creates a usage record from individual counts.
    /// - Parameters:
    ///   - input: Uncached input tokens.
    ///   - output: Output tokens.
    ///   - cacheRead: Cache hit tokens.
    ///   - cacheWrite5m: 5-minute cache write tokens.
    ///   - cacheWrite1h: 1-hour cache write tokens.
    ///   - webSearchRequests: Web search requests.
    ///   - speed: Billing speed.
    ///   - inferenceGeo: Inference location.
    public init(
        input: Int = 0,
        output: Int = 0,
        cacheRead: Int = 0,
        cacheWrite5m: Int = 0,
        cacheWrite1h: Int = 0,
        webSearchRequests: Int = 0,
        speed: Speed = .standard,
        inferenceGeo: InferenceGeo = .global
    ) {
        self.init(
            counts: ClaudeTokenCounts(
                input: input,
                output: output,
                cacheRead: cacheRead,
                cacheWrite5m: cacheWrite5m,
                cacheWrite1h: cacheWrite1h,
                webSearchRequests: webSearchRequests
            ),
            speed: speed,
            inferenceGeo: inferenceGeo
        )
    }

    /// Merges a later record of the same streamed response: counts only grow, modifiers follow the later line.
    public func merged(with other: ClaudeTokenUsage) -> ClaudeTokenUsage {
        ClaudeTokenUsage(counts: counts.merged(with: other.counts), speed: other.speed, inferenceGeo: other.inferenceGeo)
    }
}
