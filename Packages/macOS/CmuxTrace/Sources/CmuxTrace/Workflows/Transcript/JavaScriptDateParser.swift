public import Foundation

/// `Date.parse` for the ISO 8601 shapes transcripts use: `YYYY-MM-DD`, then optionally `THH:MM`,
/// `:SS`, a fraction and `Z` or `±HH:MM`. A date-only string is UTC midnight; a date-time without a
/// zone is local time, as in JavaScript. Anything else is NaN.
public struct JavaScriptDateParser: Sendable {
    private let localZone: TimeZone

    /// Creates a parser.
    /// - Parameter localZone: Zone for date-times written without an offset.
    public init(localZone: TimeZone = .current) {
        self.localZone = localZone
    }

    /// Epoch milliseconds of `text`, or NaN.
    public func milliseconds(from text: String) -> Double {
        let scalars = Array(text.unicodeScalars)
        var index = 0
        func digits(_ count: Int) -> Int? {
            guard index + count <= scalars.count else { return nil }
            var value = 0
            for offset in 0..<count {
                let scalar = scalars[index + offset]
                guard scalar.isASCIIDigit else { return nil }
                value = value * 10 + Int(scalar.value - 0x30)
            }
            index += count
            return value
        }
        func take(_ character: Unicode.Scalar) -> Bool {
            guard index < scalars.count, scalars[index] == character else { return false }
            index += 1
            return true
        }

        guard let year = digits(4), take("-"), let month = digits(2), take("-"), let day = digits(2),
              (1...12).contains(month), (1...31).contains(day)
        else { return .nan }
        let dateOnly = LocalClock.Fields(year: year, month: month - 1, day: day, hour: 0, minute: 0, second: 0, millisecond: 0)
        guard index < scalars.count else {
            return LocalClock(timeZone: TimeZone(identifier: "UTC") ?? .gmt).instant(of: dateOnly)
        }
        guard take("T"), let hour = digits(2), take(":"), let minute = digits(2), hour <= 24, minute < 60 else { return .nan }
        var second = 0
        var millisecond = 0
        if take(":") {
            guard let value = digits(2), value < 60 else { return .nan }
            second = value
            if take(".") {
                var scale = 100
                var count = 0
                while index < scalars.count, scalars[index].isASCIIDigit {
                    millisecond += Int(scalars[index].value - 0x30) * scale
                    scale /= 10
                    index += 1
                    count += 1
                }
                guard count > 0 else { return .nan }
            }
        }
        let fields = LocalClock.Fields(year: year, month: month - 1, day: day, hour: hour, minute: minute, second: second, millisecond: millisecond)
        if index == scalars.count {
            return LocalClock(timeZone: localZone).instant(of: fields)
        }
        let utc = LocalClock(timeZone: TimeZone(identifier: "UTC") ?? .gmt).instant(of: fields)
        if take("Z"), index == scalars.count { return utc }
        guard index < scalars.count, scalars[index] == "+" || scalars[index] == "-" else { return .nan }
        let sign = scalars[index] == "+" ? -1.0 : 1.0
        index += 1
        guard let offsetHours = digits(2), take(":"), let offsetMinutes = digits(2), index == scalars.count else { return .nan }
        return utc + sign * Double(offsetHours * 60 + offsetMinutes) * 60_000
    }
}
