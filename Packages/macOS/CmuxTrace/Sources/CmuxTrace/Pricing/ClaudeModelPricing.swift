/// Everything needed to price one Claude model family from its transcript usage.
public struct ClaudeModelPricing: Sendable, Hashable {
    /// Pricing key, the model id without release suffix (for example `claude-opus-5-5`).
    public let key: String
    /// Standard-speed rates over time.
    public let standard: [RatePeriod<ClaudeTokenRates>]
    /// Fast-mode rates over time; outside every period fast usage is not priceable.
    public let fast: [RatePeriod<ClaudeTokenRates>]
    /// Whether `inference_geo: "us"` is accepted and billed at 1.1x (Claude 4.6 and later).
    public let supportsUSInference: Bool
    /// Whether requests above ``ClaudeRateCard/largePromptThreshold`` were billed at a premium.
    ///
    /// True for the older 1M-context betas, whose premium this card does not carry: such requests
    /// stay unpriced instead of being billed at the standard rates.
    public let billsLargePromptsAtPremium: Bool

    /// Creates a model entry.
    /// - Parameters:
    ///   - key: Pricing key matched against transcript model ids.
    ///   - standard: Standard-speed rate periods.
    ///   - fast: Fast-mode rate periods, empty when fast mode was never billable.
    ///   - supportsUSInference: Whether US-only inference is billable for this model.
    ///   - billsLargePromptsAtPremium: Whether prompts above the large-prompt threshold cost more.
    public init(
        key: String,
        standard: [RatePeriod<ClaudeTokenRates>],
        fast: [RatePeriod<ClaudeTokenRates>] = [],
        supportsUSInference: Bool,
        billsLargePromptsAtPremium: Bool = false
    ) {
        self.key = key
        self.standard = standard
        self.fast = fast
        self.supportsUSInference = supportsUSInference
        self.billsLargePromptsAtPremium = billsLargePromptsAtPremium
    }
}
