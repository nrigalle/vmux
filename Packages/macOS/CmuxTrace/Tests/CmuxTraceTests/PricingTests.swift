import Foundation
import Testing
@testable import CmuxTrace

@Suite("Pricing")
struct PricingTests {
    private let claude = ClaudeCostCalculator()
    private let openAI = OpenAICostCalculator()
    private let september = Date(utcYear: 2026, month: 9, day: 15)

    private func expectClose(_ actual: Double?, _ expected: Double, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let actual else {
            Issue.record("expected \(expected), got nil", sourceLocation: sourceLocation)
            return
        }
        #expect(abs(actual - expected) < 1e-9, "expected \(expected), got \(actual)", sourceLocation: sourceLocation)
    }

    @Test(arguments: [
        ("claude-opus-5-5", "claude-opus-5-5"),
        ("claude-opus-5", "claude-opus-5"),
        ("claude-haiku-4-5-20251001", "claude-haiku-4-5"),
        ("claude-3-7-sonnet-latest", "claude-3-7-sonnet"),
        ("claude-opus-4-7-20260101.1", "claude-opus-4-7"),
        ("gpt-5-2025-08-07", "gpt-5"),
        ("gpt-5.5-2026-07-28_beta", "gpt-5.5"),
    ])
    func matcherResolvesReleaseSuffixes(model: String, key: String) {
        let matcher = ModelKeyMatcher(keys: ["claude-opus-5", "claude-opus-5-5", "claude-haiku-4-5", "claude-3-7-sonnet", "claude-opus-4-7", "gpt-5", "gpt-5.5"])
        #expect(matcher.key(for: model) == key)
    }

    @Test(arguments: ["claude-opus-5-9", "gpt-5.5-unpublished", "claude-unknown", "<synthetic>", "gpt-5-202501011"])
    func matcherRejectsUnknownSiblings(model: String) {
        let matcher = ModelKeyMatcher(keys: ["claude-opus-5", "gpt-5", "gpt-5.5"])
        #expect(matcher.key(for: model) == nil)
    }

    @Test func opus55MatchesClaudeCodesOwnCostRecord() {
        let usage = ClaudeTokenUsage(input: 2, output: 91, cacheRead: 9_531, cacheWrite1h: 25_297)
        expectClose(claude.cost(of: usage, model: "claude-opus-5-5", at: september), 0.2061102)
    }

    @Test func fastUSInferenceAndWebSearchStack() {
        let usage = ClaudeTokenUsage(input: 1_000_000, output: 1_000_000, webSearchRequests: 2, speed: .fast, inferenceGeo: .us)
        expectClose(claude.cost(of: usage, model: "claude-opus-4-8", at: september), (10 + 50) * 1.1 + 0.02)
    }

    @Test func usInferenceAppliesToEveryTokenCategory() {
        let usage = ClaudeTokenUsage(
            input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000,
            cacheWrite5m: 1_000_000, cacheWrite1h: 1_000_000, inferenceGeo: .us
        )
        expectClose(claude.cost(of: usage, model: "claude-opus-4-7", at: september), 46.75 * 1.1)
    }

    @Test func historicalFastWindowUsesItsRates() {
        let usage = ClaudeTokenUsage(
            input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000,
            cacheWrite5m: 1_000_000, cacheWrite1h: 1_000_000, speed: .fast
        )
        expectClose(claude.cost(of: usage, model: "claude-opus-4-6", at: Date(utcYear: 2026, month: 3, day: 1)), 280.5)
        expectClose(claude.cost(of: usage, model: "claude-opus-4-6", at: september), 46.75)
        #expect(claude.cost(of: usage, model: "claude-opus-4-7", at: september) == nil)
    }

    @Test func cacheReadMultipliersFollowTheModel() {
        let reads = ClaudeTokenUsage(cacheRead: 1_000_000)
        expectClose(claude.cost(of: reads, model: "claude-fable-5-1", at: september), 0.25)
        expectClose(claude.cost(of: reads, model: "claude-fable-5", at: september), 1)
        expectClose(claude.cost(of: reads, model: "claude-opus-5-5", at: september), 0.2)
        expectClose(claude.cost(of: reads, model: "claude-opus-5", at: september), 0.5)
    }

    @Test func sonnet5KeepsItsLaunchPrice() {
        let usage = ClaudeTokenUsage(input: 1_000_000, output: 1_000_000)
        expectClose(claude.cost(of: usage, model: "claude-sonnet-5", at: september), 12)
        expectClose(claude.cost(of: usage, model: "claude-sonnet-5-5", at: september), 12)
    }

    @Test func emptyUsageIsFreeEvenForUnknownModels() {
        #expect(claude.cost(of: ClaudeTokenUsage(), model: "<synthetic>", at: september) == 0)
        #expect(claude.cost(of: ClaudeTokenUsage(output: 1), model: "<synthetic>", at: september) == nil)
    }

    @Test func unknownModifiersStayUnpriced() {
        #expect(claude.cost(of: ClaudeTokenUsage(input: 10, speed: .unrecognized), model: "claude-opus-5", at: september) == nil)
        #expect(claude.cost(of: ClaudeTokenUsage(input: 10, inferenceGeo: .unrecognized), model: "claude-opus-5", at: september) == nil)
        #expect(claude.cost(of: ClaudeTokenUsage(input: 10, inferenceGeo: .us), model: "claude-haiku-4-5", at: september) == nil)
    }

    @Test func premiumLongContextOnOlderBetasStaysUnpriced() {
        #expect(claude.cost(of: ClaudeTokenUsage(input: 150_000, cacheRead: 60_000), model: "claude-sonnet-4-5", at: september) == nil)
        expectClose(claude.cost(of: ClaudeTokenUsage(input: 150_000, cacheRead: 50_000), model: "claude-sonnet-4-5", at: september), 0.465)
    }

    @Test func oneMillionContextMarkerIsIgnored() {
        let usage = ClaudeTokenUsage(input: 1_000_000)
        expectClose(claude.cost(of: usage, model: "claude-opus-5-5[1m]", at: september), 4)
    }

    @Test func haiku35PriceDropAppliesFromItsDate() {
        let usage = ClaudeTokenUsage(input: 1_000_000)
        expectClose(claude.cost(of: usage, model: "claude-3-5-haiku-20241022", at: Date(utcYear: 2024, month: 12, day: 2)), 1)
        expectClose(claude.cost(of: usage, model: "claude-3-5-haiku-20241022", at: Date(utcYear: 2024, month: 12, day: 3)), 0.8)
    }

    @Test func openAIRequestsSwitchTierAboveTheThreshold() {
        let short = OpenAITokenUsage(input: 100_000, cachedInput: 90_000, output: 10_000)
        expectClose(openAI.cost(ofRequest: short, model: "gpt-6-astra", at: september), 0.69)
        let long = OpenAITokenUsage(input: 300_000, cachedInput: 250_000, output: 20_000)
        expectClose(openAI.cost(ofRequest: long, model: "gpt-6-astra", at: september), 3.0)
        expectClose(openAI.cost(ofRequest: long, model: "gpt-5.4-mini", at: september), (50_000 * 0.75 + 250_000 * 0.075 + 20_000 * 4.5) / 1_000_000)
    }

    @Test func unsplitUsageIsExactOnlyWhenNoRequestCanBeLong() {
        let large = OpenAITokenUsage(input: 300_000, cachedInput: 250_000, output: 20_000)
        #expect(OpenAIRequestClass(batch: large) == .unsplit)
        let priced = openAI.cost(of: large, model: "gpt-6-astra", requestClass: .unsplit, at: september)
        expectClose(priced?.usd, 1.75)
        #expect(priced?.isExact == false)
        #expect(OpenAIRequestClass(batch: OpenAITokenUsage(input: 200_000, cachedInput: 0, output: 0)) == .short)
        #expect(openAI.cost(of: large, model: "gpt-5.4-mini", requestClass: .unsplit, at: september)?.isExact == true)
    }

    @Test func openAIPriceCutsFollowTheirDates() {
        let usage = OpenAITokenUsage(input: 200_000, cachedInput: 0, output: 0)
        expectClose(openAI.cost(ofRequest: usage, model: "gpt-5.6-sol", at: Date(utcYear: 2026, month: 8, day: 20)), 1)
        #expect(openAI.cost(ofRequest: usage, model: "gpt-5.6-sol", at: Date(utcYear: 2026, month: 8, day: 21)) == nil)
        expectClose(openAI.cost(ofRequest: usage, model: "gpt-5.6-sol", at: Date(utcYear: 2026, month: 8, day: 22)), 0.8)
        expectClose(openAI.cost(ofRequest: usage, model: "gpt-5.6-luna", at: Date(utcYear: 2026, month: 7, day: 29)), 0.2)
        expectClose(openAI.cost(ofRequest: usage, model: "gpt-5.6-luna", at: september), 0.04)
    }

    @Test func bucketsRepriceWithoutRereading() {
        var claudeBuckets = ClaudeUsageBuckets()
        let utc = TimeZone(identifier: "UTC")!
        claudeBuckets.add(ClaudeTokenUsage(input: 1_000_000), model: "claude-opus-5-5", at: september, timeZone: utc)
        claudeBuckets.add(ClaudeTokenUsage(input: 1_000_000), model: "claude-opus-5-5", at: september.addingTimeInterval(3_600), timeZone: utc)
        claudeBuckets.add(ClaudeTokenUsage(output: 10), model: "claude-unknown", at: september, timeZone: utc)
        let priced = claude.price(claudeBuckets)
        expectClose(priced.cost.usd, 8)
        #expect(priced.cost.isComplete == false)
        #expect(priced.responseCount == 3)
        #expect(priced.cost(on: LocalDay(containing: september, in: utc)).usd == priced.cost.usd)
    }

    @Test func unpublishedOpenAIModelsStayUnpriced() {
        let usage = OpenAITokenUsage(input: 10, cachedInput: 0, output: 10)
        #expect(openAI.cost(ofRequest: usage, model: "gpt-5.3-codex-spark", at: september) == nil)
        #expect(openAI.cost(ofRequest: .zero, model: "gpt-5.3-codex-spark", at: september) == 0)
    }

    @Test func pricedCostTracksCompleteness() {
        var total = PricedCost.zero
        total.add(1.5)
        total.add(nil)
        total.add(usd: 2, isExact: true)
        #expect(total.usd == 3.5)
        #expect(total.isComplete == false)
        #expect((PricedCost(usd: 1) + PricedCost(usd: 2)).isComplete)
    }

    @Test func utcDaysMatchFoundation() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        for (year, month, day) in [(1970, 1, 1), (2024, 2, 29), (2026, 9, 28), (2100, 3, 1)] {
            let expected = calendar.date(from: DateComponents(year: year, month: month, day: day))
            #expect(Date(utcYear: year, month: month, day: day) == expected)
        }
    }
}
