import Foundation
import Testing
@testable import CmuxTrace

@Suite("Usage summary")
struct UsageSummaryTests {
    private let today = LocalDay(ordinal: 20_000)

    /// A snapshot with spend on given days back from today, per agent.
    private func snapshot(claude: [Int: Double], codex: [Int: Double], partial: Set<Int> = []) -> SessionIndexSnapshot {
        func days(_ spend: [Int: Double]) -> [LocalDay: PricedCost] {
            Dictionary(uniqueKeysWithValues: spend.map { (today.advanced(by: -$0.key), PricedCost(usd: $0.value, isComplete: !partial.contains($0.key))) })
        }
        var all = days(claude)
        for (day, cost) in days(codex) { all[day, default: .zero].add(cost) }
        return SessionIndexSnapshot(
            sessions: [],
            costByDay: all,
            costByDayByProvider: [.claude: days(claude), .codex: days(codex)],
            isComplete: true,
            builtAt: Date(timeIntervalSince1970: 0)
        )
    }

    @Test func todayThirtyDaysAndEverythingAreSummedWithTheirSplit() {
        let summary = UsageSummary(
            snapshot: snapshot(claude: [0: 10, 1: 5, 29: 2, 30: 100, 200: 1_000], codex: [0: 3, 12: 4]),
            today: today
        )
        #expect(summary.today.total.usd == 13)
        #expect(summary.today.cost(of: .claude).usd == 10)
        #expect(summary.today.cost(of: .codex).usd == 3)
        // The window is today and the 29 days before it: day 30 is out.
        #expect(summary.lastThirtyDays.total.usd == 24)
        #expect(summary.lastThirtyDays.cost(of: .claude).usd == 17)
        #expect(summary.lastThirtyDays.cost(of: .codex).usd == 7)
        #expect(summary.allTime.total.usd == 1_124)
        #expect(summary.allTime.cost(of: .claude).usd == 1_117)
        #expect(summary.firstDay == today.advanced(by: -200))
    }

    @Test func aDayThatCouldNotBeFullyPricedMarksItsPeriodsAsLowerBounds() {
        let summary = UsageSummary(snapshot: snapshot(claude: [0: 10, 5: 5], codex: [:], partial: [5]), today: today)
        #expect(summary.today.total.isComplete)
        #expect(!summary.lastThirtyDays.total.isComplete)
        #expect(!summary.allTime.total.isComplete)
        #expect(summary.lastThirtyDays.cost(of: .codex) == .zero)
    }

    @Test func noUsageGivesZerosAndNoFirstDay() {
        let summary = UsageSummary(snapshot: .empty, today: today)
        #expect(summary.today.total == .zero)
        #expect(summary.allTime.total == .zero)
        #expect(summary.firstDay == nil)
    }
}
