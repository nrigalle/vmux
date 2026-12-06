import Foundation
import Testing
@testable import CmuxTrace

@Suite("Session index")
struct SessionIndexTests {
    private let fixtures = TranscriptFixtures()
    private let utc = TimeZone(identifier: "UTC")!
    private let mainID = "3a62c323-f105-4ba1-998d-89718e7ef034"

    private func configuration(_ directory: TestDirectory, cache: Bool = false) -> SessionIndexConfiguration {
        SessionIndexConfiguration(
            claudeHomes: [directory.url.appendingPathComponent("claude")],
            codexHome: directory.url.appendingPathComponent("codex"),
            timeZone: utc,
            cacheURL: cache ? directory.url.appendingPathComponent("cache/index.plist") : nil
        )
    }

    private func writeClaudeSession(_ directory: TestDirectory) throws {
        try directory.write([
            fixtures.claudeUser("Ship the cache release", at: "2030-01-01T10:00:00.000Z"),
            fixtures.claudeAssistant(id: "m1", at: "2030-01-01T10:00:05.000Z", input: 1_000_000),
        ], to: "claude/projects/-Users-me-project/\(mainID).jsonl")
        try directory.write([
            fixtures.claudeAssistant(id: "s1", at: "2030-01-01T10:01:00.000Z", input: 1_000_000, sidechain: true),
        ], to: "claude/projects/-Users-me-project/\(mainID)/subagents/agent-a1.jsonl")
        try directory.write([
            fixtures.claudeAssistant(id: "x1", at: "2030-01-01T10:02:00.000Z", input: 1_000_000),
        ], to: "claude/projects/-Users-me-project/agent-legacy.jsonl")
    }

    private func writeCodexThreads(_ directory: TestDirectory) throws {
        try directory.write([
            fixtures.codexMeta(id: "root-thread", at: "2030-01-01T11:00:00.000Z"),
            fixtures.codexTurn(model: "gpt-6-astra", at: "2030-01-01T11:00:01.000Z"),
            fixtures.codexUserItem("Review the reader", at: "2030-01-01T11:00:02.000Z"),
            fixtures.codexTokens(total: (100_000, 90_000, 10_000), last: (100_000, 90_000, 10_000), at: "2030-01-01T11:00:03.000Z"),
        ], to: "codex/sessions/2030/01/01/rollout-2030-01-01T11-00-00-root-thread.jsonl")
        try directory.write([
            fixtures.codexMeta(id: "child-thread", at: "2030-01-01T11:05:00.000Z", source: ["subagent": ["thread_spawn": ["parent_thread_id": "root-thread"]]]),
            fixtures.codexTurn(model: "gpt-6-astra", at: "2030-01-01T11:05:01.000Z"),
            fixtures.codexTokens(total: (100_000, 90_000, 10_000), last: (100_000, 90_000, 10_000), at: "2030-01-01T11:05:03.000Z"),
        ], to: "codex/sessions/2030/01/01/rollout-2030-01-01T11-05-00-child-thread.jsonl")
        try directory.write([
            fixtures.codexMeta(id: "exec-thread", at: "2030-01-01T12:00:00.000Z", source: "exec"),
            fixtures.codexTurn(model: "gpt-6-astra", at: "2030-01-01T12:00:01.000Z"),
            fixtures.codexTokens(total: (100_000, 90_000, 10_000), last: (100_000, 90_000, 10_000), at: "2030-01-01T12:00:03.000Z"),
        ], to: "codex/sessions/2030/01/01/rollout-2030-01-01T12-00-00-exec-thread.jsonl")
        try directory.write([#"{"id":"root-thread","thread_name":"Reader   review","updated_at":"2030-01-01T11:10:00Z"}"#], to: "codex/session_index.jsonl")
    }

    @Test func subagentsAndChildThreadsBillToTheirSession() async throws {
        let directory = try TestDirectory()
        try writeClaudeSession(directory)
        try writeCodexThreads(directory)
        let index = SessionIndex(configuration: configuration(directory))
        await index.refresh()
        let snapshot = await index.snapshot

        #expect(snapshot.isComplete)
        #expect(snapshot.sessions.map(\.id) == [
            SessionID(provider: .codex, nativeID: "root-thread"),
            SessionID(provider: .claude, nativeID: mainID),
        ])
        let claude = try #require(snapshot.sessions.first { $0.id.provider == .claude })
        #expect(abs(claude.usage.cost.usd - 8) < 1e-9)
        #expect(claude.firstPrompt == "Ship the cache release")
        let codex = try #require(snapshot.sessions.first { $0.id.provider == .codex })
        #expect(abs(codex.usage.cost.usd - 1.38) < 1e-9)
        #expect(codex.automaticTitle == "Reader review")
        #expect(codex.firstPrompt == "Review the reader")

        let day = LocalDay(containing: Date(utcYear: 2030, month: 1, day: 1), in: utc)
        #expect(abs(snapshot.cost(on: day).usd - (8 + 1.38 + 0.69)) < 1e-9)
    }

    @Test func appendsVanishedFilesAndTheCacheAreFollowed() async throws {
        let directory = try TestDirectory()
        try writeClaudeSession(directory)
        let index = SessionIndex(configuration: configuration(directory, cache: true))
        await index.refresh()
        try await index.saveCache()

        let path = directory.url.appendingPathComponent("claude/projects/-Users-me-project/\(mainID).jsonl").path
        try directory.append(fixtures.claudeAssistant(id: "m2", at: "2030-01-01T10:10:00.000Z", input: 1_000_000) + "\n", to: path)
        await index.refresh()
        #expect(abs((await index.snapshot).sessions[0].usage.cost.usd - 12) < 1e-9)

        let restored = SessionIndex(configuration: configuration(directory, cache: true))
        await restored.loadCache()
        #expect((await restored.snapshot).sessions.count == 1)
        #expect((await restored.snapshot).isComplete == false)

        try FileManager.default.removeItem(atPath: path)
        await index.refresh()
        #expect((await index.snapshot).sessions.isEmpty)
    }

    @Test func updatesDeliverTheCurrentSnapshotFirst() async throws {
        let directory = try TestDirectory()
        try writeClaudeSession(directory)
        let index = SessionIndex(configuration: configuration(directory))
        var updates = await index.updates().makeAsyncIterator()
        #expect(await updates.next() == SessionIndexSnapshot.empty)
        await index.refresh()
        let next = await updates.next()
        #expect(next?.sessions.count == 1)
    }
}
