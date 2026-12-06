import Foundation
import Testing
@testable import CmuxTrace

@Suite("Rate card feed")
struct RateCardFeedTests {
    private let merger = RateCardMerger(bundledClaude: .published, bundledOpenAI: .published)
    private let day = Date(utcYear: 2026, month: 10, day: 2)

    private func entries(_ json: String) throws -> [String: LiteLLMPriceEntry] {
        try JSONDecoder().decode([String: LiteLLMPriceEntry].self, from: Data(json.utf8))
    }

    @Test func pricesMatchingTheCardsChangeNothing() throws {
        var observations = FeedRateObservations()
        let feed = try entries(#"""
        {"claude-opus-5-5": {"litellm_provider": "anthropic", "input_cost_per_token": 4e-06, "output_cost_per_token": 2e-05,
         "cache_read_input_token_cost": 2e-07, "cache_creation_input_token_cost": 5e-06, "cache_creation_input_token_cost_above_1hr": 8e-06},
         "sample_spec": {"input_cost_per_token": "text"}}
        """#)
        #expect(merger.observe(feed, on: day, into: &observations) == false)
        #expect(observations == FeedRateObservations())
    }

    @Test func newModelsArePricedFromTheStart() throws {
        var observations = FeedRateObservations()
        let feed = try entries(#"""
        {"claude-opus-6": {"litellm_provider": "anthropic", "input_cost_per_token": 3e-06, "output_cost_per_token": 1.5e-05, "cache_read_input_token_cost": 1.5e-07}}
        """#)
        #expect(merger.observe(feed, on: day, into: &observations))
        let calculator = ClaudeCostCalculator(rateCard: merger.cards(with: observations).claude)
        let usage = ClaudeTokenUsage(input: 1_000_000, cacheWrite5m: 1_000_000, inferenceGeo: .us)
        let cost = try #require(calculator.cost(of: usage, model: "claude-opus-6-20261001", at: Date(utcYear: 2026, month: 9, day: 1)))
        #expect(abs(cost - (3 + 3.75) * 1.1) < 1e-9)
    }

    @Test func priceChangesApplyFromTheDayTheyAreSeen() throws {
        var observations = FeedRateObservations()
        let feed = try entries(#"""
        {"gpt-6-sol": {"litellm_provider": "openai", "input_cost_per_token": 1e-06, "output_cost_per_token": 5e-06, "cache_read_input_token_cost": 1e-07,
         "input_cost_per_token_above_272k_tokens": 2e-06, "output_cost_per_token_above_272k_tokens": 7.5e-06}}
        """#)
        #expect(merger.observe(feed, on: day, into: &observations))
        #expect(merger.observe(feed, on: day.addingTimeInterval(86_400), into: &observations) == false)
        let calculator = OpenAICostCalculator(rateCard: merger.cards(with: observations).openAI)
        let request = OpenAITokenUsage(input: 1_000_000, cachedInput: 0, output: 0)
        #expect(calculator.cost(ofRequest: request, model: "gpt-6-sol", at: day.addingTimeInterval(-1)) == 4)
        #expect(calculator.cost(ofRequest: request, model: "gpt-6-sol", at: day) == 2)
    }

    @Test func implausibleJumpsAndIncompleteEntriesAreIgnored() throws {
        var observations = FeedRateObservations()
        let feed = try entries(#"""
        {"gpt-6-astra": {"litellm_provider": "openai", "input_cost_per_token": 0.001, "output_cost_per_token": 0.005},
         "claude-opus-6": {"litellm_provider": "anthropic", "input_cost_per_token": 3e-06, "output_cost_per_token": 1.5e-05},
         "anthropic/claude-opus-5-5": {"input_cost_per_token": 9e-06, "output_cost_per_token": 9e-05, "cache_read_input_token_cost": 9e-07}}
        """#)
        #expect(merger.observe(feed, on: day, into: &observations) == false)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CMUX_TRACE_LITELLM_TABLE"] != nil))
    func liveTableAgreesWithTheVerifiedCards() throws {
        let path = try #require(ProcessInfo.processInfo.environment["CMUX_TRACE_LITELLM_TABLE"])
        let feed = try JSONDecoder().decode([String: LiteLLMPriceEntry].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        var observations = FeedRateObservations()
        _ = merger.observe(feed, on: day, into: &observations)
        let changed = observations.claude.filter { !$0.value.contains { $0.since == .distantPast } }.keys.sorted()
            + observations.openAI.filter { !$0.value.contains { $0.since == .distantPast } }.keys.sorted()
        #expect(changed.isEmpty, "feed disagrees with the verified cards on: \(changed)")
    }
}
