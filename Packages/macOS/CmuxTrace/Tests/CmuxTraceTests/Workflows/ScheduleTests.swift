import Foundation
import Testing
@testable import CmuxTrace

@Suite("Schedules")
struct ScheduleTests {
    private let hour = 3_600_000.0

    private func local(_ zone: String, _ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Double {
        LocalClock(timeZone: TimeZone(identifier: zone)!).instant(of: LocalClock.Fields(year: year, month: month, day: day, hour: hour, minute: minute, second: 0, millisecond: 0))
    }

    @Test func intervalsSplitIntoTheLargestExactUnit() {
        #expect(IntervalUnit.split(3_600_000) == (1, .hours))
        #expect(IntervalUnit.split(604_800_000) == (1, .weeks))
        #expect(IntervalUnit.split(90_000) == (90, .seconds))
        #expect(IntervalUnit.split(120_000) == (2, .minutes))
        #expect(IntervalUnit.split(1_500) == (2, .seconds))
        #expect(IntervalUnit.hours.milliseconds(of: 2) == 7_200_000)
        #expect(IntervalUnit.minutes.milliseconds(of: 0) == 60_000)
        #expect(IntervalUnit.weeks.milliseconds(of: 3) == 3 * 604_800_000)
    }

    @Test func validity() {
        #expect(ScheduleRecurrence.interval(everyMs: 1_000).isValid)
        #expect(!ScheduleRecurrence.interval(everyMs: 0).isValid)
        #expect(!ScheduleRecurrence.interval(everyMs: 1.5).isValid)
        #expect(ScheduleRecurrence.weekly(weekdays: [5], atMinute: 540).isValid)
        #expect(!ScheduleRecurrence.weekly(weekdays: [], atMinute: 540).isValid)
        #expect(!ScheduleRecurrence.weekly(weekdays: [7], atMinute: 540).isValid)
        #expect(ScheduleRecurrence.monthly(day: 31, atMinute: 0).isValid)
        #expect(!ScheduleRecurrence.monthly(day: 32, atMinute: 0).isValid)
        #expect(!ScheduleRecurrence.daily(atMinute: 1_440).isValid)
    }

    @Test func summaries() {
        #expect(ScheduleRecurrence.interval(everyMs: 3_600_000).summary == "every 1 hour")
        #expect(ScheduleRecurrence.interval(everyMs: 300_000).summary == "every 5 minutes")
        #expect(ScheduleRecurrence.daily(atMinute: 540).summary == "every day at 09:00")
        #expect(ScheduleRecurrence.weekly(weekdays: [5, 1], atMinute: 540).summary == "every Mon, Fri at 09:00")
        #expect(ScheduleRecurrence.monthly(day: 31, atMinute: 1_080).summary == "monthly on day 31 at 18:00")
        #expect(ScheduleRecurrence.daily(atMinute: 1_439).summary == "every day at 23:59")
    }

    /// The parity table: Monday 1 June 2026, local time.
    @Test(arguments: ["UTC", "Europe/Paris", "America/New_York", "Asia/Kolkata"])
    func nextFireParityTable(zone: String) {
        let timeZone = TimeZone(identifier: zone)!
        let eight = local(zone, 2026, 5, 1, 8, 0)
        let ten = local(zone, 2026, 5, 1, 10, 0)
        #expect(ScheduleRecurrence.interval(everyMs: 5_000).nextDelayMilliseconds(after: eight, in: timeZone) == 5_000)
        #expect(ScheduleRecurrence.daily(atMinute: 540).nextDelayMilliseconds(after: eight, in: timeZone) == hour)
        #expect(ScheduleRecurrence.daily(atMinute: 540).nextDelayMilliseconds(after: ten, in: timeZone) == 23 * hour)
        #expect(ScheduleRecurrence.weekly(weekdays: [1], atMinute: 540).nextDelayMilliseconds(after: eight, in: timeZone) == hour)
        #expect(ScheduleRecurrence.weekly(weekdays: [1], atMinute: 540).nextDelayMilliseconds(after: ten, in: timeZone) == 167 * hour)
        #expect(ScheduleRecurrence.monthly(day: 1, atMinute: 540).nextDelayMilliseconds(after: eight, in: timeZone) == hour)
    }

    @Test func monthlyUsesTheLastDayOfShorterMonths() {
        let timeZone = TimeZone(identifier: "UTC")!
        let now = local("UTC", 2026, 1, 1, 0, 0)
        let fire = now + ScheduleRecurrence.monthly(day: 31, atMinute: 540).nextDelayMilliseconds(after: now, in: timeZone)
        #expect(fire == local("UTC", 2026, 1, 28, 9, 0))
    }

    @Test func daylightSavingGapsMoveForwardAndRepeatsTakeTheFirstOccurrence() {
        let zone = "America/New_York"
        let timeZone = TimeZone(identifier: zone)!
        let springMidnight = local(zone, 2026, 2, 8, 0, 0)
        #expect(ScheduleRecurrence.daily(atMinute: 150).nextDelayMilliseconds(after: springMidnight, in: timeZone) == 2.5 * hour)
        let fallMidnight = local(zone, 2026, 10, 1, 0, 0)
        #expect(ScheduleRecurrence.daily(atMinute: 90).nextDelayMilliseconds(after: fallMidnight, in: timeZone) == 1.5 * hour)
        #expect(ScheduleRecurrence.daily(atMinute: 180).nextDelayMilliseconds(after: fallMidnight, in: timeZone) == 4 * hour)
    }

    @Test func calendarDelaysNeverDropBelowOneSecond() {
        let timeZone = TimeZone(identifier: "UTC")!
        let almost = local("UTC", 2026, 5, 1, 9, 0) - 10
        #expect(ScheduleRecurrence.daily(atMinute: 540).nextDelayMilliseconds(after: almost, in: timeZone) == 1_000)
    }
}
