import Foundation
import Testing
@testable import CmuxTrace

@Suite("Codex rollouts")
struct CodexRolloutTests {
    private let fixtures = TranscriptFixtures()
    private let utc = TimeZone(identifier: "UTC")!
    private let calculator = OpenAICostCalculator()

    private func scan(_ path: String) throws -> CodexRolloutState {
        let stamp = try #require(FileStamp(path: path))
        let folder = CodexRolloutFolder(timeZone: utc, fallbackDate: stamp.modified)
        return try IncrementalFileScanner().scan(path: path, stamp: stamp, previous: nil, folder: folder).state
    }

    private func requests(_ state: CodexRolloutState) -> [OpenAIUsageBuckets.Key: OpenAITokenUsage] {
        state.usage.usage
    }

    @Test func consecutiveTotalsCountEachRequestOnce() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.codexMeta(id: "thread-1", at: "2026-09-28T10:00:00.000Z"),
            fixtures.codexTurn(model: "gpt-6-astra", at: "2026-09-28T10:00:01.000Z"),
            fixtures.codexTokens(total: (100_000, 90_000, 10_000), last: (100_000, 90_000, 10_000), at: "2026-09-28T10:00:02.000Z"),
            fixtures.codexTokens(total: (100_000, 90_000, 10_000), last: (100_000, 90_000, 10_000), at: "2026-09-28T10:00:03.000Z"),
            fixtures.codexTokens(total: (200_000, 180_000, 20_000), last: (100_000, 90_000, 10_000), at: "2026-09-28T10:00:04.000Z"),
        ], to: "rollout.jsonl")
        let state = try scan(path)
        let priced = calculator.price(state.usage)
        #expect(state.usage.requestCount == 2)
        #expect(abs(priced.cost.usd - 1.38) < 1e-9)
        #expect(priced.cost.isComplete)
        #expect(state.threadID == "thread-1")
        #expect(state.source == .cli)
    }

    @Test func continuationFilesCountOnlyTheirOwnRequests() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.codexMeta(id: "thread-1", at: "2026-09-28T10:00:00.000Z"),
            fixtures.codexTurn(model: "gpt-6-astra", at: "2026-09-28T10:00:01.000Z"),
            fixtures.codexTokens(total: (5_000_000, 4_000_000, 90_000), last: (100_000, 90_000, 10_000), at: "2026-09-28T10:00:02.000Z"),
        ], to: "rollout.jsonl")
        let priced = calculator.price(try scan(path).usage)
        #expect(abs(priced.cost.usd - 0.69) < 1e-9)
    }

    @Test func counterRestartsStartOver() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.codexTurn(model: "gpt-6-astra", at: "2026-09-28T10:00:01.000Z"),
            fixtures.codexTokens(total: (1_000_000, 900_000, 5_000), last: (100_000, 90_000, 500), at: "2026-09-28T10:00:02.000Z"),
            fixtures.codexTokens(total: (80_000, 30_000, 200), last: (80_000, 30_000, 200), at: "2026-09-28T10:00:03.000Z"),
        ], to: "rollout.jsonl")
        let state = try scan(path)
        #expect(state.usage.requestCount == 2)
        let total = state.usage.usage.values.reduce(OpenAITokenUsage.zero) { sum, next in
            var sum = sum
            sum += next
            return sum
        }
        #expect(total == OpenAITokenUsage(input: 180_000, cachedInput: 120_000, output: 700))
    }

    @Test func unexplainedJumpsBecomeUnsplitBatches() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.codexTurn(model: "gpt-6-astra", at: "2026-09-28T10:00:01.000Z"),
            fixtures.codexTokens(total: (10_000, 0, 100), last: (10_000, 0, 100), at: "2026-09-28T10:00:02.000Z"),
            fixtures.codexTokens(total: (600_000, 0, 1_100), last: (290_000, 0, 500), at: "2026-09-28T10:00:03.000Z"),
        ], to: "rollout.jsonl")
        let state = try scan(path)
        let classes = Set(requests(state).keys.map(\.requestClass))
        #expect(classes == [.short, .unsplit])
        #expect(calculator.price(state.usage).cost.isComplete == false)
    }

    @Test func modelSwitchesSplitTheBuckets() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.codexTurn(model: "gpt-6-astra", at: "2026-09-28T10:00:01.000Z"),
            fixtures.codexTokens(total: (1_000, 0, 10), last: (1_000, 0, 10), at: "2026-09-28T10:00:02.000Z"),
            fixtures.codexTurn(model: "gpt-5.6-sol", at: "2026-09-28T10:00:03.000Z"),
            fixtures.codexTokens(total: (2_000, 0, 20), last: (1_000, 0, 10), at: "2026-09-28T10:00:04.000Z"),
        ], to: "rollout.jsonl")
        let models = Set(requests(try scan(path)).keys.map(\.model))
        #expect(models == ["gpt-6-astra", "gpt-5.6-sol"])
    }

    @Test(arguments: [true, false])
    func firstPromptReadsBothFormats(newFormat: Bool) throws {
        let directory = try TestDirectory()
        let prompt = newFormat
            ? fixtures.codexUserItem("Review   the\nrollout reader", at: "2026-09-28T10:00:02.000Z")
            : fixtures.codexLegacyUserMessage("Review   the\nrollout reader", at: "2026-09-28T10:00:02.000Z")
        let path = try directory.write([
            fixtures.codexMeta(id: "thread-1", at: "2026-09-28T10:00:00.000Z"),
            prompt,
            fixtures.codexUserItem("later prompt", at: "2026-09-28T10:05:00.000Z"),
        ], to: "rollout.jsonl")
        #expect(try scan(path).firstPrompt == "Review the rollout reader")
    }

    @Test func compactionSnapshotsAreNeverDecoded() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.codexTurn(model: "gpt-6-astra", at: "2026-09-28T10:00:01.000Z"),
            fixtures.codexCompacted(containing: #"{"type":"event_msg","payload":{"type":"token_count"}}"#, at: "2026-09-28T10:00:02.000Z"),
        ], to: "rollout.jsonl")
        #expect(try scan(path).usage.isEmpty)
    }

    @Test func subagentSourcesNameTheirParent() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.codexMeta(
                id: "child",
                at: "2026-09-28T10:00:00.000Z",
                source: ["subagent": ["thread_spawn": ["parent_thread_id": "parent-1", "depth": 1]]]
            ),
        ], to: "rollout.jsonl")
        let state = try scan(path)
        #expect(state.source == .subagent)
        #expect(state.parentThreadID == "parent-1")
    }
}
