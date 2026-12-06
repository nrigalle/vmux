public import Foundation

/// How far back the history list reaches, counted in whole local days.
public enum HistoryDateRange: String, Sendable, Hashable, Codable, CaseIterable {
    case anyTime
    case today
    /// Today and the six days before.
    case last7Days
    /// Today and the twenty-nine days before.
    case last30Days

    /// The earliest activity time the range keeps, or nil for no limit.
    /// - Parameters:
    ///   - now: The current time.
    ///   - calendar: Calendar and time zone of "today".
    public func earliestActivity(now: Date, calendar: Calendar) -> Date? {
        let daysBack: Int
        switch self {
        case .anyTime: return nil
        case .today: daysBack = 0
        case .last7Days: daysBack = 6
        case .last30Days: daysBack = 29
        }
        let midnight = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -daysBack, to: midnight)
    }
}
