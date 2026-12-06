public import Foundation

/// The two days a usage record belongs to: its UTC day, which selects the rate period (vendors
/// change prices at UTC midnight), and its local day, which decides what "today" means on screen.
public struct UsageDay: Sendable, Hashable, Codable {
    /// Days since 1970-01-01 in UTC.
    public let utcOrdinal: Int32
    /// The local calendar day.
    public let local: LocalDay

    /// Creates the pair for a record timestamp.
    /// - Parameters:
    ///   - date: When the usage was recorded.
    ///   - timeZone: Zone of the local day.
    public init(containing date: Date, in timeZone: TimeZone) {
        utcOrdinal = Int32((date.timeIntervalSince1970 / 86_400).rounded(.down))
        local = LocalDay(containing: date, in: timeZone)
    }

    /// Midnight UTC of ``utcOrdinal``, the instant used to look up rate periods.
    public var utcStart: Date {
        Date(timeIntervalSince1970: TimeInterval(utcOrdinal) * 86_400)
    }
}
