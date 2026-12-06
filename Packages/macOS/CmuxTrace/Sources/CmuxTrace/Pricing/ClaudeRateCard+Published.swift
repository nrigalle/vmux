import Foundation

extension ClaudeRateCard {
    /// Rates from platform.claude.com/docs/en/about-claude/pricing.
    ///
    /// Cache writes cost 1.25x (5 minutes) and 2x (1 hour) the input price. Cache reads cost 0.1x,
    /// except Opus 5.5 (0.05x) and Fable 5.1 / Mythos 5.1 (0.025x). Fast-mode windows mirror the
    /// dates each fast tier was billable; a transcript line outside them stays unpriced.
    public static let published = ClaudeRateCard(
        verifiedOn: Date(utcYear: 2026, month: 9, day: 28),
        models: [
            ClaudeModelPricing(key: "claude-fable-5-1", standard: always(tier10CacheRead025), supportsUSInference: true),
            ClaudeModelPricing(key: "claude-mythos-5-1", standard: always(tier10CacheRead025), supportsUSInference: true),
            ClaudeModelPricing(key: "claude-fable-5", standard: always(tier10), supportsUSInference: true),
            ClaudeModelPricing(key: "claude-mythos-5", standard: always(tier10), supportsUSInference: true),
            ClaudeModelPricing(
                key: "claude-opus-5-5",
                standard: always(opus55),
                fast: always(opus55Fast),
                supportsUSInference: true
            ),
            ClaudeModelPricing(
                key: "claude-opus-5",
                standard: always(tier5),
                fast: [RatePeriod(start: Date(utcYear: 2026, month: 7, day: 25), rates: tier10)],
                supportsUSInference: true
            ),
            ClaudeModelPricing(
                key: "claude-opus-4-8",
                standard: always(tier5),
                fast: [RatePeriod(start: Date(utcYear: 2026, month: 5, day: 29), rates: tier10)],
                supportsUSInference: true
            ),
            ClaudeModelPricing(
                key: "claude-opus-4-7",
                standard: always(tier5),
                fast: [
                    RatePeriod(
                        start: Date(utcYear: 2026, month: 5, day: 13),
                        end: Date(utcYear: 2026, month: 7, day: 24),
                        rates: tier30
                    ),
                ],
                supportsUSInference: true
            ),
            ClaudeModelPricing(
                key: "claude-opus-4-6",
                standard: always(tier5),
                fast: [
                    RatePeriod(
                        start: Date(utcYear: 2026, month: 2, day: 8),
                        end: Date(utcYear: 2026, month: 6, day: 29),
                        rates: tier30
                    ),
                    RatePeriod(start: Date(utcYear: 2026, month: 6, day: 29), rates: tier5),
                ],
                supportsUSInference: true
            ),
            ClaudeModelPricing(key: "claude-opus-4-5", standard: always(tier5), supportsUSInference: false),
            ClaudeModelPricing(key: "claude-opus-4-1", standard: always(tier15), supportsUSInference: false),
            ClaudeModelPricing(key: "claude-opus-4", standard: always(tier15), supportsUSInference: false),
            ClaudeModelPricing(key: "claude-sonnet-5-5", standard: always(tier2), supportsUSInference: true),
            ClaudeModelPricing(key: "claude-sonnet-5", standard: always(tier2), supportsUSInference: true),
            ClaudeModelPricing(key: "claude-sonnet-4-6", standard: always(tier3), supportsUSInference: true),
            ClaudeModelPricing(
                key: "claude-sonnet-4-5",
                standard: always(tier3),
                supportsUSInference: false,
                billsLargePromptsAtPremium: true
            ),
            ClaudeModelPricing(
                key: "claude-sonnet-4",
                standard: always(tier3),
                supportsUSInference: false,
                billsLargePromptsAtPremium: true
            ),
            ClaudeModelPricing(key: "claude-haiku-4-5", standard: always(tier1), supportsUSInference: false),
            ClaudeModelPricing(key: "claude-3-7-sonnet", standard: always(tier3), supportsUSInference: false),
            ClaudeModelPricing(key: "claude-3-5-sonnet", standard: always(tier3), supportsUSInference: false),
            ClaudeModelPricing(key: "claude-3-sonnet", standard: always(tier3), supportsUSInference: false),
            ClaudeModelPricing(
                key: "claude-3-5-haiku",
                standard: [
                    RatePeriod(end: Date(utcYear: 2024, month: 12, day: 3), rates: tier1),
                    RatePeriod(start: Date(utcYear: 2024, month: 12, day: 3), rates: haiku35),
                ],
                supportsUSInference: false
            ),
            ClaudeModelPricing(key: "claude-3-opus", standard: always(tier15), supportsUSInference: false),
            ClaudeModelPricing(key: "claude-3-haiku", standard: always(haiku3), supportsUSInference: false),
        ]
    )

    private static func always(_ rates: ClaudeTokenRates) -> [RatePeriod<ClaudeTokenRates>] {
        [RatePeriod(rates: rates)]
    }

    private static let tier10CacheRead025 = ClaudeTokenRates(
        input: 10, output: 50, cacheRead: 0.25, cacheWrite5m: 12.5, cacheWrite1h: 20
    )
    private static let tier10 = ClaudeTokenRates(input: 10, output: 50, cacheRead: 1, cacheWrite5m: 12.5, cacheWrite1h: 20)
    private static let opus55 = ClaudeTokenRates(input: 4, output: 20, cacheRead: 0.2, cacheWrite5m: 5, cacheWrite1h: 8)
    private static let opus55Fast = ClaudeTokenRates(input: 8, output: 40, cacheRead: 0.4, cacheWrite5m: 10, cacheWrite1h: 16)
    private static let tier30 = ClaudeTokenRates(input: 30, output: 150, cacheRead: 3, cacheWrite5m: 37.5, cacheWrite1h: 60)
    private static let tier15 = ClaudeTokenRates(input: 15, output: 75, cacheRead: 1.5, cacheWrite5m: 18.75, cacheWrite1h: 30)
    private static let tier5 = ClaudeTokenRates(input: 5, output: 25, cacheRead: 0.5, cacheWrite5m: 6.25, cacheWrite1h: 10)
    private static let tier3 = ClaudeTokenRates(input: 3, output: 15, cacheRead: 0.3, cacheWrite5m: 3.75, cacheWrite1h: 6)
    private static let tier2 = ClaudeTokenRates(input: 2, output: 10, cacheRead: 0.2, cacheWrite5m: 2.5, cacheWrite1h: 4)
    private static let tier1 = ClaudeTokenRates(input: 1, output: 5, cacheRead: 0.1, cacheWrite5m: 1.25, cacheWrite1h: 2)
    private static let haiku35 = ClaudeTokenRates(input: 0.8, output: 4, cacheRead: 0.08, cacheWrite5m: 1, cacheWrite1h: 1.6)
    private static let haiku3 = ClaudeTokenRates(input: 0.25, output: 1.25, cacheRead: 0.03, cacheWrite5m: 0.3, cacheWrite1h: 0.5)
}
