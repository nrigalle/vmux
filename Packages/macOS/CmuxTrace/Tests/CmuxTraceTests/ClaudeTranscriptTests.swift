import Foundation
import Testing
@testable import CmuxTrace

@Suite("Claude transcripts")
struct ClaudeTranscriptTests {
    private let fixtures = TranscriptFixtures()
    private let utc = TimeZone(identifier: "UTC")!
    private let calculator = ClaudeCostCalculator()
    private let scanner = IncrementalFileScanner()

    private func scan(_ path: String, previous: IndexedFile<ClaudeTranscriptState>? = nil, created: Date? = nil) throws -> IndexedFile<ClaudeTranscriptState> {
        let stamp = try #require(FileStamp(path: path))
        let folder = ClaudeTranscriptFolder(context: context(created: created ?? stamp.created), fallbackDate: stamp.modified)
        return try scanner.scan(path: path, stamp: stamp, previous: previous, folder: folder)
    }

    private func context(created: Date) -> ClaudeTranscriptContext {
        ClaudeTranscriptContext(timeZone: utc, fileCreated: created)
    }

    private func cost(_ file: IndexedFile<ClaudeTranscriptState>, created: Date) -> PricedUsage {
        calculator.price(file.state.usage(using: context(created: created)))
    }

    private let longAgo = Date(utcYear: 2026, month: 1, day: 1)

    /// Plugin prompts cannot become the person's first prompt, even with identical text.
    @Test func pluginOriginIsNotTheHumanHistoryPrompt() throws {
        let directory = try TestDirectory()
        let machine = #"{"type":"user","origin":{"kind":"plugin","name":"cmux-transport"},"message":{"role":"user","content":"From Lead #abc: prove it"}}"#
        let human = #"{"type":"user","origin":{"kind":"human"},"message":{"role":"user","content":"From Lead #abc: prove it"}}"#
        let onlyPlugin = try directory.write([machine], to: "plugin.jsonl")
        #expect(try scan(onlyPlugin).state.firstPrompt == nil)
        let both = try directory.write([machine, human], to: "both.jsonl")
        #expect(try scan(both).state.firstPrompt == "From Lead #abc: prove it")
    }

    /// Array text remains human through transcript folding, history search and title fallback.
    @Test func humanArrayPromptReachesHistory() throws {
        let directory = try TestDirectory()
        let machine = #"{"type":"user","origin":{"kind":"plugin","name":"cmux-transport"},"message":{"content":[{"type":"text","text":"machine secret"}]}}"#
        let human = #"{"type":"user","message":{"content":[{"type":"image","source":{}},{"type":"text","text":"Fix the sidebar"}]}}"#
        let path = try directory.write([machine, human], to: "array.jsonl")
        let prompt = try scan(path).state.firstPrompt
        let summary = SessionSummary(id: SessionID(provider: .claude, nativeID: "array"),
            automaticTitle: nil, firstPrompt: prompt, cwd: nil, gitBranch: nil, model: nil,
            startedAt: nil, lastActivityAt: Date(), usage: PricedUsage(), contextTokens: nil,
            toolCalls: nil, transcriptPath: path, hasSkippedLines: false)
        let rows = HistoryQuery(filter: HistoryFilter(searchText: "sidebar")).rows(
            from: [summary], names: [:], pins: [], now: Date(), calendar: Calendar(identifier: .gregorian))
        #expect(rows.count == 1)
        #expect(rows.first?.title == "Fix the sidebar")
        #expect(try scan(directory.write([machine], to: "machine-array.jsonl")).state.firstPrompt == nil)
    }

    @Test func streamedResponseIsCountedOnceWithItsFinalOutput() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.claudeAssistant(id: "m1", at: "2026-09-28T10:00:00.000Z", input: 1_000_000, output: 3),
            fixtures.claudeAssistant(id: "m1", at: "2026-09-28T10:00:01.000Z", input: 1_000_000, output: 3),
            fixtures.claudeAssistant(id: "m1", at: "2026-09-28T10:00:02.000Z", input: 1_000_000, output: 50_000),
            fixtures.claudeAssistant(id: "m2", at: "2026-09-28T10:01:00.000Z", output: 50_000),
        ], to: "t.jsonl")
        let file = try scan(path, created: longAgo)
        let priced = cost(file, created: longAgo)
        #expect(priced.responseCount == 2)
        #expect(abs(priced.cost.usd - (4 + 1 + 1)) < 1e-9)
        #expect(priced.cost.isComplete)
    }

    @Test func zeroUsageErrorLinesStayFree() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.claudeAssistant(id: "m1", at: "2026-09-28T10:00:00.000Z", model: "<synthetic>"),
            fixtures.claudeAssistant(id: "m2", at: "2026-09-28T10:00:01.000Z", input: 10),
        ], to: "t.jsonl")
        let file = try scan(path, created: longAgo)
        #expect(cost(file, created: longAgo).cost.isComplete)
        #expect(file.state.model == "claude-opus-5-5")
    }

    @Test func replayedHistoryOnlyCountsWithoutOwnUsage() throws {
        let directory = try TestDirectory()
        let created = Date(utcYear: 2026, month: 9, day: 28).addingTimeInterval(12 * 3_600)
        let path = try directory.write([
            fixtures.claudeAssistant(id: "old", at: "2026-09-28T09:00:00.000Z", input: 1_000_000),
            fixtures.claudeAssistant(id: "new", at: "2026-09-28T13:00:00.000Z", input: 2_000_000),
        ], to: "t.jsonl")
        let file = try scan(path, created: created)
        #expect(abs(cost(file, created: created).cost.usd - 8) < 1e-9)

        let copied = try directory.write([
            fixtures.claudeAssistant(id: "old", at: "2026-09-28T09:00:00.000Z", input: 1_000_000),
        ], to: "copy.jsonl")
        let copiedFile = try scan(copied, created: created)
        #expect(abs(cost(copiedFile, created: created).cost.usd - 4) < 1e-9)
    }

    @Test func firstPromptSkipsInjectedTextAndCollapsesWhitespace() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.claudeUser("<local-command-caveat>Caveat: ignore</local-command-caveat>", at: "2026-09-28T09:59:00.000Z"),
            fixtures.claudeUser("  Fix   the\n\nsidebar  ", at: "2026-09-28T10:00:00.000Z"),
            fixtures.claudeUser("second prompt", at: "2026-09-28T10:05:00.000Z"),
            fixtures.claudeTitle(ai: "Sidebar fix"),
            fixtures.claudeTitle(custom: "  My session  "),
        ], to: "t.jsonl")
        let state = try scan(path).state
        #expect(state.firstPrompt == "Fix the sidebar")
        #expect(state.aiTitle == "Sidebar fix")
        #expect(state.customTitle == "My session")
        #expect(state.cwd == "/Users/me/project")
        #expect(state.startedAt == TimestampParser().date(from: "2026-09-28T09:59:00.000Z"))
    }

    @Test func appendsFoldIncrementallyAndPartialLinesWait() throws {
        let directory = try TestDirectory()
        let first = fixtures.claudeAssistant(id: "m1", at: "2026-09-28T10:00:00.000Z", input: 1_000_000)
        let second = fixtures.claudeAssistant(id: "m2", at: "2026-09-28T10:01:00.000Z", input: 1_000_000)
        let path = try directory.write([first], to: "t.jsonl")
        let initial = try scan(path, created: longAgo)

        let splitPoint = second.utf8.count / 2
        try directory.append(String(second.prefix(splitPoint)), to: path)
        let partial = try scan(path, previous: initial, created: longAgo)
        #expect(partial.resumeOffset == initial.resumeOffset)
        #expect(cost(partial, created: longAgo).responseCount == 1)

        try directory.append(String(second.dropFirst(splitPoint)) + "\n", to: path)
        let complete = try scan(path, previous: partial, created: longAgo)
        let fresh = try scan(path, created: longAgo)
        #expect(complete.state == fresh.state)
        #expect(cost(complete, created: longAgo).responseCount == 2)
    }

    @Test func rewrittenFilesAreRescannedFromTheStart() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.claudeAssistant(id: "m1", at: "2026-09-28T10:00:00.000Z", input: 1_000_000),
        ], to: "t.jsonl")
        let initial = try scan(path, created: longAgo)
        try directory.write([
            fixtures.claudeAssistant(id: "x1", at: "2026-09-28T11:00:00.000Z", input: 2_000_000, cwd: "/tmp/other"),
            fixtures.claudeAssistant(id: "x2", at: "2026-09-28T11:01:00.000Z", input: 2_000_000, cwd: "/tmp/other"),
        ], to: "t.jsonl")
        let rescanned = try scan(path, previous: initial, created: longAgo)
        #expect(rescanned.state.cwd == "/tmp/other")
        #expect(abs(cost(rescanned, created: longAgo).cost.usd - 16) < 1e-9)
    }

    @Test func oversizedLinesAreSkippedAndCounted() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.claudeToolResult(at: "2026-09-28T10:00:00.000Z", bytes: 4_000),
            fixtures.claudeAssistant(id: "m1", at: "2026-09-28T10:00:01.000Z", input: 1_000_000),
        ], to: "t.jsonl")
        let stamp = try #require(FileStamp(path: path))
        let folder = ClaudeTranscriptFolder(context: context(created: longAgo), fallbackDate: stamp.modified)
        let small = IncrementalFileScanner(reader: JSONLReader(chunkSize: 512, maxLineBytes: 1_024))
        let file = try small.scan(path: path, stamp: stamp, previous: nil, folder: folder)
        #expect(file.state.oversizedLines == 1)
        #expect(cost(file, created: longAgo).responseCount == 1)
    }
}
