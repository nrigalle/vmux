public import Foundation

/// The set of Claude models this app can price, with the date the rates were checked.
public struct ClaudeRateCard: Sendable {
    /// Prompt size, in tokens, above which the older 1M-context betas billed a premium.
    public static let largePromptThreshold = 200_000

    /// Day the rates were last compared with the vendor's pricing page.
    public let verifiedOn: Date
    private let modelsByKey: [String: ClaudeModelPricing]
    private let matcher: ModelKeyMatcher

    /// Creates a rate card.
    /// - Parameters:
    ///   - verifiedOn: Day the rates were last checked against the published prices.
    ///   - models: Model entries; a later entry replaces an earlier one with the same key.
    public init(verifiedOn: Date, models: [ClaudeModelPricing]) {
        self.verifiedOn = verifiedOn
        var byKey: [String: ClaudeModelPricing] = [:]
        for model in models { byKey[model.key] = model }
        modelsByKey = byKey
        matcher = ModelKeyMatcher(keys: Array(byKey.keys))
    }

    /// Every model entry, in no particular order.
    public var models: [ClaudeModelPricing] { Array(modelsByKey.values) }

    /// The pricing entry for a transcript model id such as `claude-opus-5-5` or `claude-haiku-4-5-20251001`.
    ///
    /// The `[1m]` context marker some tools append is ignored: every model with a 1M window
    /// bills it at standard rates, and older betas are guarded by ``ClaudeModelPricing/billsLargePromptsAtPremium``.
    public func pricing(forModel model: String) -> ClaudeModelPricing? {
        let normalized = model.replacingOccurrences(of: "[1m]", with: "")
        guard let key = matcher.key(for: normalized) else { return nil }
        return modelsByKey[key]
    }
}
