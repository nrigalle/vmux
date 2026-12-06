public import Foundation

/// A calendar day in a given time zone, stored as days since 1970-01-01 in that zone.
///
/// Cheap to compute (one zone-offset lookup) and to store as a dictionary key; "today" for the usage
/// footer and budget is the ``LocalDay`` containing now.
public struct LocalDay: Sendable, Hashable, Comparable, Codable {
    /// Days since 1970-01-01 in the zone the day was computed in.
    public let ordinal: Int32

    /// Creates a day from its ordinal.
    public init(ordinal: Int32) {
        self.ordinal = ordinal
    }

    /// The day containing `date` in `timeZone`.
    public init(containing date: Date, in timeZone: TimeZone) {
        let local = date.timeIntervalSince1970 + TimeInterval(timeZone.secondsFromGMT(for: date))
        ordinal = Int32((local / 86_400).rounded(.down))
    }

    /// The day `count` days later (earlier when negative).
    public func advanced(by count: Int) -> LocalDay {
        LocalDay(ordinal: ordinal + Int32(count))
    }

    public static func < (lhs: LocalDay, rhs: LocalDay) -> Bool {
        lhs.ordinal < rhs.ordinal
    }
}
