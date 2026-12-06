import Foundation

extension RateCardMerger {
    /// The bundled cards with every observed change applied in date order.
    ///
    /// Bundled rules the feed does not carry (fast mode, US inference, older premiums) are kept.
    /// A new Claude model is assumed to accept US inference, as every model since Claude 4.6 does.
    func cards(with observations: FeedRateObservations) -> (claude: ClaudeRateCard, openAI: OpenAIRateCard) {
        var claudeModels = Dictionary(bundledClaude.models.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for (key, changes) in observations.claude {
            var standard = claudeModels[key]?.standard ?? []
            for change in changes.sorted(by: { $0.since < $1.since }) {
                standard = standard.replacing(from: change.since, with: change.rates)
            }
            let base = claudeModels[key]
            claudeModels[key] = ClaudeModelPricing(
                key: key,
                standard: standard,
                fast: base?.fast ?? [],
                supportsUSInference: base?.supportsUSInference ?? true,
                billsLargePromptsAtPremium: base?.billsLargePromptsAtPremium ?? false
            )
        }

        var openAIModels = Dictionary(bundledOpenAI.models.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for (key, changes) in observations.openAI {
            let base = openAIModels[key]
            var standard = base?.standard ?? []
            var longContext = base?.longContext
            for change in changes.sorted(by: { $0.since < $1.since }) {
                if longContext != nil || change.longContext != nil {
                    // Before a long tier existed, long requests were billed at the standard rates.
                    longContext = (longContext ?? standard).replacing(from: change.since, with: change.longContext ?? change.standard)
                }
                standard = standard.replacing(from: change.since, with: change.standard)
            }
            openAIModels[key] = OpenAIModelPricing(key: key, standard: standard, longContext: longContext)
        }

        return (
            ClaudeRateCard(verifiedOn: bundledClaude.verifiedOn, models: Array(claudeModels.values)),
            OpenAIRateCard(verifiedOn: bundledOpenAI.verifiedOn, models: Array(openAIModels.values))
        )
    }
}
