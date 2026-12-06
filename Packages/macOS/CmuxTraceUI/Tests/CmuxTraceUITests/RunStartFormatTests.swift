import Foundation
import Testing
@testable import CmuxTraceUI

@Suite("Run start format")
struct RunStartFormatTests {
    private let format: TraceFormat = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return TraceFormat(locale: Locale(identifier: "en_US"), calendar: calendar)
    }()

    @Test func todayAndYesterdayAreNamedThenTheDate() {
        let now = Date(utcYear: 2026, month: 9, day: 29).addingTimeInterval(15 * 3_600)
        #expect(format.runStart(Date(utcYear: 2026, month: 9, day: 29).addingTimeInterval(10 * 3_600 + 12 * 60), now: now) == "Today 10:12\u{202F}AM")
        #expect(format.runStart(Date(utcYear: 2026, month: 9, day: 28).addingTimeInterval(9 * 3_600 + 40 * 60), now: now) == "Yesterday 9:40\u{202F}AM")
        #expect(format.runStart(Date(utcYear: 2026, month: 9, day: 20).addingTimeInterval(9 * 3_600), now: now).hasPrefix("Sep 20"))
        #expect(format.runStart(Date(utcYear: 2025, month: 1, day: 3), now: now) == "Jan 3, 2025")
    }
}
