public import Foundation

/// Local wall-clock arithmetic with JavaScript `Date` semantics, for one time zone.
///
/// Converting a local time to an instant follows ECMAScript's "compatible" rule: a time skipped by a
/// daylight-saving jump moves forward by the jump (02:30 becomes 03:30), and a time that happens twice
/// resolves to its first occurrence. Out-of-range fields roll over like `new Date(y, m, d, h, min)`.
struct LocalClock: Sendable {
    /// Fields of a local date and time; month is zero-based like JavaScript's.
    struct Fields: Sendable, Hashable {
        var year: Int
        var month: Int
        var day: Int
        var hour: Int
        var minute: Int
        var second: Int
        var millisecond: Int
    }

    private static let millisecondsPerDay = 86_400_000.0

    let timeZone: TimeZone

    /// The local fields of an instant given in epoch milliseconds.
    func fields(of instantMs: Double) -> Fields {
        let offsetMs = Double(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: instantMs / 1_000))) * 1_000
        let localMs = instantMs + offsetMs
        let days = (localMs / Self.millisecondsPerDay).rounded(.down)
        var remainder = Int(localMs - days * Self.millisecondsPerDay)
        let (year, month, day) = civilDate(daysSinceEpoch: Int(days))
        let hour = remainder / 3_600_000
        remainder -= hour * 3_600_000
        let minute = remainder / 60_000
        remainder -= minute * 60_000
        let second = remainder / 1_000
        return Fields(year: year, month: month - 1, day: day, hour: hour, minute: minute, second: second, millisecond: remainder - second * 1_000)
    }

    /// The instant, in epoch milliseconds, of local `fields`, with day-light saving resolved as JavaScript does.
    func instant(of fields: Fields) -> Double {
        let yearShift = Int((Double(fields.month) / 12).rounded(.down))
        let month = fields.month - yearShift * 12
        let days = daysSinceEpoch(year: fields.year + yearShift, month: month + 1, day: 1) + fields.day - 1
        let localMs = Double(days) * Self.millisecondsPerDay
            + Double(fields.hour) * 3_600_000 + Double(fields.minute) * 60_000
            + Double(fields.second) * 1_000 + Double(fields.millisecond)

        let offsetBefore = offsetMs(at: localMs - Self.millisecondsPerDay)
        let offsetAfter = offsetMs(at: localMs + Self.millisecondsPerDay)
        let candidates = Set([offsetBefore, offsetAfter]).map { localMs - $0 }.filter { offsetMs(at: $0) == localMs - $0 }
        if let earliest = candidates.min() { return earliest }
        // The local time falls in a gap: keep the offset that applied before the jump.
        return localMs - offsetBefore
    }

    /// Weekday of local `fields`, 0 for Sunday through 6 for Saturday.
    func weekday(of fields: Fields) -> Int {
        let days = daysSinceEpoch(year: fields.year, month: fields.month + 1, day: fields.day)
        return ((days + 4) % 7 + 7) % 7
    }

    /// Number of days in a zero-based `month` of `year`.
    func daysInMonth(year: Int, month: Int) -> Int {
        let start = daysSinceEpoch(year: year, month: month + 1, day: 1)
        let next = month == 11 ? daysSinceEpoch(year: year + 1, month: 1, day: 1) : daysSinceEpoch(year: year, month: month + 2, day: 1)
        return next - start
    }

    private func offsetMs(at instantMs: Double) -> Double {
        Double(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: instantMs / 1_000))) * 1_000
    }

    /// Days since 1970-01-01 of a proleptic Gregorian date with a one-based month.
    private func daysSinceEpoch(year: Int, month: Int, day: Int) -> Int {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * ((month + 9) % 12) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// The proleptic Gregorian date, month one-based, of a day count since 1970-01-01.
    private func civilDate(daysSinceEpoch days: Int) -> (year: Int, month: Int, day: Int) {
        let shifted = days + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthIndex = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * monthIndex + 2) / 5 + 1
        let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }
}
