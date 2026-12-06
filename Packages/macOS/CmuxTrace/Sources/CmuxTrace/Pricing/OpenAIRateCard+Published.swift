import Foundation

extension OpenAIRateCard {
    /// Rates from developers.openai.com/api/docs/pricing (standard processing tier).
    ///
    /// Long-context tiers bill 2x input and 1.5x output. A price change leaves its announcement day
    /// unpriced because the switch time was not published. Research previews without a published price
    /// (such as `gpt-5.3-codex-spark`) are deliberately absent so their usage stays unpriced.
    public static let published = OpenAIRateCard(
        verifiedOn: Date(utcYear: 2026, month: 9, day: 28),
        models: [
            twoTier("gpt-6-astra", always(OpenAITokenRates(input: 10, cachedInput: 1, output: 50))),
            twoTier("gpt-6-sol", always(OpenAITokenRates(input: 2, cachedInput: 0.2, output: 10))),
            twoTier("gpt-6-luna", always(OpenAITokenRates(input: 0.1, cachedInput: 0.01, output: 0.5))),
            twoTier("gpt-5.6-sol", changed(
                on: Date(utcYear: 2026, month: 8, day: 21),
                from: OpenAITokenRates(input: 5, cachedInput: 0.5, output: 30),
                to: OpenAITokenRates(input: 4, cachedInput: 0.4, output: 20)
            )),
            twoTier("gpt-5.6-terra", changed(
                on: Date(utcYear: 2026, month: 7, day: 30),
                from: OpenAITokenRates(input: 2.5, cachedInput: 0.25, output: 15),
                to: OpenAITokenRates(input: 2, cachedInput: 0.2, output: 12)
            )),
            twoTier("gpt-5.6-luna", changed(
                on: Date(utcYear: 2026, month: 7, day: 30),
                from: OpenAITokenRates(input: 1, cachedInput: 0.1, output: 6),
                to: OpenAITokenRates(input: 0.2, cachedInput: 0.02, output: 1.2)
            )),
            twoTier("gpt-5.5", always(OpenAITokenRates(input: 5, cachedInput: 0.5, output: 30))),
            singleTier("gpt-5.5-cyber", OpenAITokenRates(input: 12.5, cachedInput: 1.25, output: 75)),
            twoTier("gpt-5.4", always(OpenAITokenRates(input: 2.5, cachedInput: 0.25, output: 15))),
            singleTier("gpt-5.4-mini", OpenAITokenRates(input: 0.75, cachedInput: 0.075, output: 4.5)),
            singleTier("gpt-5.3-codex", OpenAITokenRates(input: 1.75, cachedInput: 0.175, output: 14)),
            singleTier("gpt-5.2", OpenAITokenRates(input: 1.75, cachedInput: 0.175, output: 14)),
            singleTier("gpt-5.2-codex", OpenAITokenRates(input: 1.75, cachedInput: 0.175, output: 14)),
            singleTier("gpt-5.1", OpenAITokenRates(input: 1.25, cachedInput: 0.125, output: 10)),
            singleTier("gpt-5.1-codex-max", OpenAITokenRates(input: 1.25, cachedInput: 0.125, output: 10)),
            singleTier("gpt-5.1-codex", OpenAITokenRates(input: 1.25, cachedInput: 0.125, output: 10)),
            singleTier("gpt-5", OpenAITokenRates(input: 1.25, cachedInput: 0.125, output: 10)),
            singleTier("gpt-5-codex", OpenAITokenRates(input: 1.25, cachedInput: 0.125, output: 10)),
        ]
    )

    private static func always(_ rates: OpenAITokenRates) -> [RatePeriod<OpenAITokenRates>] {
        [RatePeriod(rates: rates)]
    }

    /// Old rates before the announcement day, new rates after it, nothing on the day itself.
    private static func changed(
        on day: Date,
        from old: OpenAITokenRates,
        to new: OpenAITokenRates
    ) -> [RatePeriod<OpenAITokenRates>] {
        [
            RatePeriod(end: day, rates: old),
            RatePeriod(start: day.addingTimeInterval(86_400), rates: new),
        ]
    }

    /// A model billed at its standard periods up to the threshold and at 2x input, 1.5x output above it.
    private static func twoTier(_ key: String, _ standard: [RatePeriod<OpenAITokenRates>]) -> OpenAIModelPricing {
        let long = standard.map { period in
            RatePeriod(
                start: period.start,
                end: period.end,
                rates: OpenAITokenRates(
                    input: period.rates.input * 2,
                    cachedInput: period.rates.cachedInput * 2,
                    output: period.rates.output * 1.5
                )
            )
        }
        return OpenAIModelPricing(key: key, standard: standard, longContext: long)
    }

    /// A model billed at `rates` whatever the request size.
    private static func singleTier(_ key: String, _ rates: OpenAITokenRates) -> OpenAIModelPricing {
        OpenAIModelPricing(key: key, standard: always(rates), longContext: nil)
    }
}
