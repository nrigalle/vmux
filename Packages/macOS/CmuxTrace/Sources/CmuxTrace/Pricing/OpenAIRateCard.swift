public import Foundation

/// The set of OpenAI models this app can price, with the date the rates were checked.
public struct OpenAIRateCard: Sendable {
    /// Request input size, in tokens, above which a long-context model bills the whole request at its long rates.
    public static let longContextThreshold = 272_000

    /// Day the rates were last compared with the vendor's pricing page.
    public let verifiedOn: Date
    private let modelsByKey: [String: OpenAIModelPricing]
    private let matcher: ModelKeyMatcher

    /// Creates a rate card.
    /// - Parameters:
    ///   - verifiedOn: Day the rates were last checked against the published prices.
    ///   - models: Model entries; a later entry replaces an earlier one with the same key.
    public init(verifiedOn: Date, models: [OpenAIModelPricing]) {
        self.verifiedOn = verifiedOn
        var byKey: [String: OpenAIModelPricing] = [:]
        for model in models { byKey[model.key] = model }
        modelsByKey = byKey
        matcher = ModelKeyMatcher(keys: Array(byKey.keys))
    }

    /// Every model entry, in no particular order.
    public var models: [OpenAIModelPricing] { Array(modelsByKey.values) }

    /// The pricing entry for a rollout model slug such as `gpt-6-astra` or `gpt-5-2025-08-07`.
    public func pricing(forModel model: String) -> OpenAIModelPricing? {
        guard let key = matcher.key(for: model) else { return nil }
        return modelsByKey[key]
    }
}
