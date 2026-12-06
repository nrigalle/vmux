/// Everything needed to price one OpenAI model from Codex rollout usage.
public struct OpenAIModelPricing: Sendable, Hashable {
    /// Pricing key, the model slug without release suffix (for example `gpt-6-astra`).
    public let key: String
    /// Short-context rates over time.
    public let standard: [RatePeriod<OpenAITokenRates>]
    /// Rates for a request whose input exceeds ``OpenAIRateCard/longContextThreshold``; nil when the
    /// model has no long-context tier and every request bills at ``standard``.
    public let longContext: [RatePeriod<OpenAITokenRates>]?

    /// Creates a model entry.
    /// - Parameters:
    ///   - key: Pricing key matched against rollout model slugs.
    ///   - standard: Short-context rate periods.
    ///   - longContext: Long-context rate periods, or nil when the model has a single tier.
    public init(key: String, standard: [RatePeriod<OpenAITokenRates>], longContext: [RatePeriod<OpenAITokenRates>]?) {
        self.key = key
        self.standard = standard
        self.longContext = longContext
    }
}
