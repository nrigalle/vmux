/// The response attributes that, with the model and date, select a Claude rate.
///
/// Responses sharing a billing class, model and day can be summed and priced once, so usage is
/// stored as counts per class and re-priced whenever the rate card changes.
public struct ClaudeBillingClass: Sendable, Hashable, Codable {
    /// Billing speed.
    public let speed: ClaudeTokenUsage.Speed
    /// Inference location.
    public let inferenceGeo: ClaudeTokenUsage.InferenceGeo
    /// Whether the prompt exceeded ``ClaudeRateCard/largePromptThreshold``.
    public let exceedsLargePromptThreshold: Bool

    /// Creates a class from explicit attributes.
    /// - Parameters:
    ///   - speed: Billing speed.
    ///   - inferenceGeo: Inference location.
    ///   - exceedsLargePromptThreshold: Whether the prompt was above the large-prompt threshold.
    public init(speed: ClaudeTokenUsage.Speed, inferenceGeo: ClaudeTokenUsage.InferenceGeo, exceedsLargePromptThreshold: Bool) {
        self.speed = speed
        self.inferenceGeo = inferenceGeo
        self.exceedsLargePromptThreshold = exceedsLargePromptThreshold
    }

    /// The class of one response.
    public init(_ usage: ClaudeTokenUsage) {
        self.init(
            speed: usage.speed,
            inferenceGeo: usage.inferenceGeo,
            exceedsLargePromptThreshold: usage.counts.promptTokens > ClaudeRateCard.largePromptThreshold
        )
    }
}
