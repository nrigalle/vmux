import Foundation

/// Compares feed prices with what the cards already say, and records the differences as dated changes.
///
/// A price moving by more than ``maxRatio`` in either direction is treated as a feed error and ignored:
/// vendors cut or raise prices by fractions, never by an order of magnitude overnight. A Claude entry
/// without a cache-read price is ignored too, because that price does not follow a fixed multiplier.
struct RateCardMerger: Sendable {
    /// Largest accepted ratio between a feed price and the price in effect.
    static let maxRatio = 5.0

    let bundledClaude: ClaudeRateCard
    let bundledOpenAI: OpenAIRateCard

    /// Records every feed price that differs from the merged cards on `day`.
    /// - Returns: Whether `observations` changed.
    func observe(_ entries: [String: LiteLLMPriceEntry], on day: Date, into observations: inout FeedRateObservations) -> Bool {
        let (claudeCard, openAICard) = cards(with: observations)
        var changed = false
        for (key, entry) in entries where !key.contains("/") {
            if key.hasPrefix("claude-"), entry.provider == nil || entry.provider == "anthropic", let rates = claudeRates(entry) {
                let known = claudeCard.pricing(forModel: key).flatMap { $0.key == key ? $0 : nil }
                let current = known?.standard.rates(at: day)
                if let current, current.isClose(to: rates) || !current.isPlausibleChange(to: rates) { continue }
                observations.claude[key, default: []].append(.init(since: known == nil ? .distantPast : day, rates: rates))
                changed = true
            } else if key.hasPrefix("gpt-"), entry.provider == nil || entry.provider == "openai", let standard = openAIRates(entry) {
                let long = openAILongRates(entry)
                let pricing = openAICard.pricing(forModel: key).flatMap { $0.key == key ? $0 : nil }
                let current = pricing?.standard.rates(at: day)
                let currentLong = pricing?.longContext?.rates(at: day)
                if let current, current.isClose(to: standard) && currentLong.isClose(to: long) || !current.isPlausibleChange(to: standard) {
                    continue
                }
                observations.openAI[key, default: []].append(.init(since: pricing == nil ? .distantPast : day, standard: standard, longContext: long))
                changed = true
            }
        }
        return changed
    }

    private func claudeRates(_ entry: LiteLLMPriceEntry) -> ClaudeTokenRates? {
        guard let input = entry.input, let output = entry.output, let cacheRead = entry.cacheRead else { return nil }
        return ClaudeTokenRates(
            input: input,
            output: output,
            cacheRead: cacheRead,
            cacheWrite5m: entry.cacheWrite5m ?? input * 1.25,
            cacheWrite1h: entry.cacheWrite1h ?? input * 2
        )
    }

    private func openAIRates(_ entry: LiteLLMPriceEntry) -> OpenAITokenRates? {
        guard let input = entry.input, let output = entry.output else { return nil }
        return OpenAITokenRates(input: input, cachedInput: entry.cacheRead ?? input, output: output)
    }

    private func openAILongRates(_ entry: LiteLLMPriceEntry) -> OpenAITokenRates? {
        guard let input = entry.inputAbove272k, let output = entry.outputAbove272k else { return nil }
        return OpenAITokenRates(input: input, cachedInput: entry.cacheReadAbove272k ?? input, output: output)
    }
}
