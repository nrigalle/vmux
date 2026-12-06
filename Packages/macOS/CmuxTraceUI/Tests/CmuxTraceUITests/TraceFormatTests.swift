import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

@Suite("Formatting")
struct TraceFormatTests {
    private let format: TraceFormat = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return TraceFormat(locale: Locale(identifier: "en_US"), calendar: calendar)
    }()

    @Test func costsKeepCentsAndFlagLowerBounds() {
        #expect(format.usd(3.0849) == "$3.08")
        #expect(format.usd(0.0042) == "$0.0042")
        #expect(format.usd(0) == "$0.00")
        #expect(format.cost(PricedCost(usd: 4.51, isComplete: false)) == "$4.51*")
    }

    @Test func tokensAreCompact() {
        #expect(format.tokens(950) == "950")
        #expect(format.tokens(89_100) == "89.1K")
        #expect(format.tokens(1_230_000) == "1.2M")
    }

    @Test func durationsShowTwoUnits() {
        #expect(format.duration(936) == "15m 36s")
        #expect(format.duration(42) == "42s")
        #expect(format.duration(7_500) == "2h 5m")
        #expect(format.duration(21 * 3_600 + 36) == "21h 1m")
        #expect(format.duration(3 * 86_400 + 1_800) == "3d 30m")
    }

    @Test func datesShortenWithDistance() {
        let now = Date(utcYear: 2026, month: 9, day: 28).addingTimeInterval(15 * 3_600)
        #expect(format.shortDate(Date(utcYear: 2026, month: 9, day: 26), now: now) == "Sep 26")
        #expect(format.shortDate(Date(utcYear: 2025, month: 7, day: 2), now: now) == "Jul 2025")
    }
}
