import Foundation
import Testing
@testable import CmuxTrace

@Suite("History")
struct HistoryTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let now = Date(utcYear: 2026, month: 9, day: 28).addingTimeInterval(12 * 3_600)

    private func summary(_ id: String, provider: SessionProvider = .claude, title: String? = nil, prompt: String? = nil, cwd: String? = "/work/api", daysAgo: Double) -> SessionSummary {
        SessionSummary(
            id: SessionID(provider: provider, nativeID: id),
            automaticTitle: title,
            firstPrompt: prompt,
            cwd: cwd,
            gitBranch: "main",
            model: "claude-opus-5-5",
            startedAt: now.addingTimeInterval(-daysAgo * 86_400 - 600),
            lastActivityAt: now.addingTimeInterval(-daysAgo * 86_400),
            usage: PricedUsage(),
            contextTokens: nil,
            toolCalls: 3,
            transcriptPath: "/tmp/\(id)",
            hasSkippedLines: false
        )
    }

    private var sessions: [SessionSummary] {
        [
            summary("a1", title: "Cache release review", daysAgo: 0),
            summary("b2", provider: .codex, prompt: "Audit the éviction policy", cwd: "/work/web", daysAgo: 3),
            summary("c3", daysAgo: 20),
            summary("d4", title: "Old telemetry", cwd: "/other/api", daysAgo: 90),
        ]
    }

    private func ids(_ filter: HistoryFilter, pins: Set<SessionID> = [], names: [SessionID: String] = [:]) -> [String] {
        HistoryQuery(filter: filter).rows(from: sessions, names: names, pins: pins, now: now, calendar: calendar).map(\.id.nativeID)
    }

    @Test func dateRangesCountWholeLocalDays() {
        #expect(ids(HistoryFilter(dateRange: .today)) == ["a1"])
        #expect(ids(HistoryFilter(dateRange: .last7Days)) == ["a1", "b2"])
        #expect(ids(HistoryFilter(dateRange: .last30Days)) == ["a1", "b2", "c3"])
        #expect(ids(HistoryFilter()) == ["a1", "b2", "c3", "d4"])
    }

    @Test func searchMatchesEveryWordIgnoringCaseAndAccents() {
        #expect(ids(HistoryFilter(searchText: "CACHE review")) == ["a1"])
        #expect(ids(HistoryFilter(searchText: "eviction")) == ["b2"])
        #expect(ids(HistoryFilter(searchText: "c3")) == ["c3"])
        #expect(ids(HistoryFilter(searchText: "cache telemetry")).isEmpty)
    }

    @Test func providerFolderAndPinsNarrowTheList() {
        let pinned = SessionID(provider: .claude, nativeID: "d4")
        #expect(ids(HistoryFilter(provider: .codex)) == ["b2"])
        #expect(ids(HistoryFilter(folder: "/work/api")) == ["a1", "c3"])
        #expect(ids(HistoryFilter(dateRange: .today, pinnedOnly: true), pins: [pinned]) == ["d4"])
    }

    @Test func namesOverrideTitlesAndFoldersDisambiguate() {
        let renamed = SessionID(provider: .claude, nativeID: "c3")
        let rows = HistoryQuery(filter: HistoryFilter()).rows(from: sessions, names: [renamed: "Named"], pins: [], now: now, calendar: calendar)
        #expect(rows.first { $0.id == renamed }?.title == "Named")
        #expect(rows.first { $0.id.nativeID == "b2" }?.title == "Audit the éviction policy")
        let labels = HistoryQuery(filter: HistoryFilter()).folders(from: sessions).map(\.label)
        #expect(labels == ["work/api", "web", "other/api"])
    }
}
