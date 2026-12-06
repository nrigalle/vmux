import Foundation

/// History rows of one day, under that day's header.
struct HistoryDayGroup: Identifiable, Equatable, Sendable {
    /// Start of the day.
    let day: Date
    /// `Today`, `Yesterday`, or the date.
    let title: String
    var rows: [HistoryRowValue]

    var id: Date { day }
}
