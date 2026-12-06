public import Foundation

/// Prices Codex usage at published OpenAI API rates.
///
/// Long-context pricing is decided per request, so usage arrives classified by ``OpenAIRequestClass``;
/// usage of unknown split that may hide a long request is priced as a lower bound and reported inexact.
public struct OpenAICostCalculator: Sendable {
    /// A price and whether it is exact.
    public struct Cost: Sendable, Hashable {
        /// Cost in USD.
        public let usd: Double
        /// False when ``usd`` is only a lower bound.
        public let isExact: Bool
    }

    private let rateCard: OpenAIRateCard

    /// Creates a calculator.
    /// - Parameter rateCard: The rates to price with; ``OpenAIRateCard/published`` unless a fresher card is loaded.
    public init(rateCard: OpenAIRateCard = .published) {
        self.rateCard = rateCard
    }

    /// The API-equivalent cost of one request in USD, or nil when the model has no published rate.
    /// - Parameters:
    ///   - usage: The request's token counts.
    ///   - model: Rollout model slug.
    ///   - date: When the request completed; selects the rate period.
    public func cost(ofRequest usage: OpenAITokenUsage, model: String, at date: Date) -> Double? {
        cost(of: usage, model: model, requestClass: OpenAIRequestClass(request: usage), at: date)?.usd
    }

    /// The API-equivalent cost of classified usage, or nil when the model or period has no published rate.
    ///
    /// Zero usage costs zero whatever the model.
    /// - Parameters:
    ///   - usage: Summed token counts.
    ///   - model: Rollout model slug.
    ///   - requestClass: Where the usage stands against the long-context threshold.
    ///   - date: Any instant of the day the usage was recorded; selects the rate period.
    public func cost(of usage: OpenAITokenUsage, model: String, requestClass: OpenAIRequestClass, at date: Date) -> Cost? {
        if usage.isZero { return Cost(usd: 0, isExact: true) }
        guard let pricing = rateCard.pricing(forModel: model) else { return nil }
        let periods: [RatePeriod<OpenAITokenRates>]
        let isExact: Bool
        switch requestClass {
        case .short:
            periods = pricing.standard
            isExact = true
        case .long:
            periods = pricing.longContext ?? pricing.standard
            isExact = true
        case .unsplit:
            periods = pricing.standard
            isExact = pricing.longContext == nil
        }
        guard let rates = periods.rates(at: date) else { return nil }
        let uncached = usage.input - usage.cachedInput
        let perMillion = Double(uncached) * rates.input
            + Double(usage.cachedInput) * rates.cachedInput
            + Double(usage.output) * rates.output
        return Cost(usd: perMillion / 1_000_000, isExact: isExact)
    }
}
