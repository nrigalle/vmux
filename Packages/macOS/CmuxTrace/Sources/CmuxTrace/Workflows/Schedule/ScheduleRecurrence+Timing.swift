public import Foundation

extension ScheduleRecurrence {
    private static let weekdayLabels = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    /// Whether the recurrence can fire: a positive safe-integer interval, a minute within the day,
    /// at least one weekday 0…6, a month day 1…31.
    public var isValid: Bool {
        switch self {
        case let .interval(everyMs):
            return everyMs.isSafeInteger && everyMs > 0
        case let .daily(atMinute):
            return Self.isMinuteOfDay(atMinute)
        case let .weekly(weekdays, atMinute):
            return Self.isMinuteOfDay(atMinute) && !weekdays.isEmpty && weekdays.allSatisfy { (0...6).contains($0) }
        case let .monthly(day, atMinute):
            return Self.isMinuteOfDay(atMinute) && (1...31).contains(day)
        }
    }

    /// Plain-language summary such as `every 5 minutes`, `every Mon, Fri at 09:00`, `monthly on day 31 at 18:00`.
    public var summary: String {
        switch self {
        case let .interval(everyMs):
            let (value, unit) = IntervalUnit.split(everyMs)
            let count = JavaScriptNumberFormatter().string(from: value)
            let unitName = value == 1 ? String(unit.rawValue.dropLast()) : unit.rawValue
            return "every \(count) \(unitName)"
        case let .daily(atMinute):
            return "every day at \(Self.clockText(atMinute))"
        case let .weekly(weekdays, atMinute):
            let days = weekdays.sorted().map { (0...6).contains($0) ? Self.weekdayLabels[$0] : "" }.joined(separator: ", ")
            return "every \(days) at \(Self.clockText(atMinute))"
        case let .monthly(day, atMinute):
            return "monthly on day \(day) at \(Self.clockText(atMinute))"
        }
    }

    /// Milliseconds from `nowMs` until the next fire: the interval itself, or the time to the next
    /// matching local wall-clock moment and never less than one second.
    /// - Parameters:
    ///   - nowMs: Current time, epoch milliseconds.
    ///   - timeZone: The user's time zone.
    public func nextDelayMilliseconds(after nowMs: Double, in timeZone: TimeZone) -> Double {
        if case let .interval(everyMs) = self { return Swift.max(1, everyMs) }
        return Swift.max(1_000, nextFireMilliseconds(after: nowMs, clock: LocalClock(timeZone: timeZone)) - nowMs)
    }

    private func nextFireMilliseconds(after nowMs: Double, clock: LocalClock) -> Double {
        let now = clock.fields(of: nowMs)
        switch self {
        case .interval:
            return nowMs
        case let .daily(atMinute):
            var probe = now
            probe.hour = atMinute / 60
            probe.minute = atMinute % 60
            probe.second = 0
            probe.millisecond = 0
            let fire = clock.instant(of: probe)
            guard fire <= nowMs else { return fire }
            var tomorrow = clock.fields(of: fire)
            tomorrow.day += 1
            return clock.instant(of: tomorrow)
        case let .weekly(weekdays, atMinute):
            let wanted = Set(weekdays)
            for add in 0...7 {
                var shifted = now
                shifted.day += add
                var probe = clock.fields(of: clock.instant(of: shifted))
                probe.hour = atMinute / 60
                probe.minute = atMinute % 60
                probe.second = 0
                probe.millisecond = 0
                let fire = clock.instant(of: probe)
                if wanted.contains(clock.weekday(of: clock.fields(of: fire))), fire > nowMs { return fire }
            }
            return nowMs + 7 * 86_400_000
        case let .monthly(day, atMinute):
            for add in 0...13 {
                let first = LocalClock.Fields(year: now.year, month: now.month + add, day: 1, hour: atMinute / 60, minute: atMinute % 60, second: 0, millisecond: 0)
                var probe = clock.fields(of: clock.instant(of: first))
                probe.day = Swift.min(day, clock.daysInMonth(year: probe.year, month: probe.month))
                let fire = clock.instant(of: probe)
                if fire > nowMs { return fire }
            }
            return nowMs + 31 * 86_400_000
        }
    }

    private static func isMinuteOfDay(_ minute: Int) -> Bool {
        (0..<1_440).contains(minute)
    }

    /// `HH:MM` of minutes after midnight.
    private static func clockText(_ minute: Int) -> String {
        let hours = minute / 60
        let minutes = minute % 60
        return (hours < 10 ? "0" : "") + String(hours) + ":" + (minutes < 10 ? "0" : "") + String(minutes)
    }
}
