public import Foundation

/// Prices Claude usage at published API rates.
///
/// A result is either exact or nil. Nil means the rate card cannot price the usage (unknown model,
/// speed, inference location, or an unpublished premium), and callers must surface the total as partial
/// rather than substitute a guess.
public struct ClaudeCostCalculator: Sendable {
    /// Flat fee per server-side web search, in USD.
    public static let webSearchFee = 0.01
    /// Multiplier for US-only inference on eligible models.
    public static let usInferenceMultiplier = 1.1

    private let rateCard: ClaudeRateCard

    /// Creates a calculator.
    /// - Parameter rateCard: The rates to price with; ``ClaudeRateCard/published`` unless a fresher card is loaded.
    public init(rateCard: ClaudeRateCard = .published) {
        self.rateCard = rateCard
    }

    /// The API-equivalent cost of one response in USD, or nil when it cannot be priced exactly.
    /// - Parameters:
    ///   - usage: The response's final usage.
    ///   - model: Transcript model id.
    ///   - date: When the response was recorded; selects the rate period.
    public func cost(of usage: ClaudeTokenUsage, model: String, at date: Date) -> Double? {
        cost(of: usage.counts, model: model, billing: ClaudeBillingClass(usage), at: date)
    }

    /// The API-equivalent cost of responses sharing a model and billing class, or nil when not priceable.
    ///
    /// Empty counts cost zero whatever the model, so zero-usage error lines never mark a total partial.
    /// - Parameters:
    ///   - counts: Summed counts.
    ///   - model: Transcript model id.
    ///   - billing: Attributes shared by the responses.
    ///   - date: Any instant of the day the responses were recorded; selects the rate period.
    public func cost(of counts: ClaudeTokenCounts, model: String, billing: ClaudeBillingClass, at date: Date) -> Double? {
        if counts.isEmpty { return 0 }
        guard let pricing = rateCard.pricing(forModel: model) else { return nil }
        if billing.exceedsLargePromptThreshold, pricing.billsLargePromptsAtPremium { return nil }

        let periods: [RatePeriod<ClaudeTokenRates>]
        switch billing.speed {
        case .standard: periods = pricing.standard
        case .fast: periods = pricing.fast
        case .unrecognized: return nil
        }
        guard let rates = periods.rates(at: date) else { return nil }

        let geoMultiplier: Double
        switch billing.inferenceGeo {
        case .global: geoMultiplier = 1
        case .us:
            guard pricing.supportsUSInference else { return nil }
            geoMultiplier = Self.usInferenceMultiplier
        case .unrecognized: return nil
        }

        let perMillion = Double(counts.input) * rates.input
            + Double(counts.output) * rates.output
            + Double(counts.cacheRead) * rates.cacheRead
            + Double(counts.cacheWrite5m) * rates.cacheWrite5m
            + Double(counts.cacheWrite1h) * rates.cacheWrite1h
        return perMillion / 1_000_000 * geoMultiplier + Double(counts.webSearchRequests) * Self.webSearchFee
    }
}
