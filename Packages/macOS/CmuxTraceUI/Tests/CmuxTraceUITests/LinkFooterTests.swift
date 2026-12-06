import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

@Suite("Link panel footer")
struct LinkFooterTests {
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private let format = TraceFormat(locale: Locale(identifier: "en_US"))

    private func text(cost: PricedCost?, sentSecondsAgo: [TimeInterval]) -> String {
        LinkFooterText.make(cost: cost, messageDates: sentSecondsAgo.map { now.addingTimeInterval(-$0) }, now: now, format: format)
    }

    @Test func itShowsTheCostAndTheMessagesOfTheLastMinute() {
        #expect(text(cost: PricedCost(usd: 8.42), sentSecondsAgo: [2, 30, 59, 61, 600]) == "$8.42 API eq. for these sessions · 3 sent/min")
    }

    @Test func aQuietTeamShowsItsCostOnly() {
        #expect(text(cost: PricedCost(usd: 8.42), sentSecondsAgo: [61, 600]) == "$8.42 API eq. for these sessions")
    }

    @Test func aCostThatIsOnlyALowerBoundIsMarked() {
        #expect(text(cost: PricedCost(usd: 1.5, isComplete: false), sentSecondsAgo: []) == "$1.50* API eq. for these sessions")
    }

    @Test func nothingKnownShowsNothing() {
        #expect(text(cost: nil, sentSecondsAgo: []).isEmpty)
        #expect(text(cost: .zero, sentSecondsAgo: []).isEmpty)
        #expect(text(cost: nil, sentSecondsAgo: [5]) == "1 sent/min")
    }
}
