import CmuxTrace
import Foundation

/// Turns history rows into display values with localized text, grouped by the day of their last
/// activity.
struct HistoryPresenter {
    let format: TraceFormat
    let now: Date
    /// Sessions an agent still runs, and what it is doing.
    var live: [SessionID: HistoryRowValue.Live] = [:]

    /// The rows in day groups, newest first: the model sorts by last activity.
    func groups(for rows: [HistoryRow]) -> [HistoryDayGroup] {
        var groups: [HistoryDayGroup] = []
        for row in rows {
            let day = format.calendar.startOfDay(for: row.lastActivityAt)
            if groups.last?.day == day {
                groups[groups.count - 1].rows.append(value(for: row))
            } else {
                groups.append(HistoryDayGroup(day: day, title: format.dayTitle(day, now: now), rows: [value(for: row)]))
            }
        }
        return groups
    }

    /// The display value of one row.
    func value(for row: HistoryRow) -> HistoryRowValue {
        let title = row.title ?? String.localizedStringWithFormat(
            String(localized: "trace.history.untitled", defaultValue: "Session %@", bundle: .module),
            row.shortID
        )
        return HistoryRowValue(
            id: row.id,
            title: title,
            provider: row.provider,
            folder: row.folderName ?? String(localized: "trace.history.noFolder", defaultValue: "No folder", bundle: .module),
            folderPath: row.cwd,
            live: live[row.id],
            time: row.lastActivityAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: format.locale, calendar: format.calendar, timeZone: format.calendar.timeZone)),
            duration: row.duration.flatMap { $0 > 0 ? format.duration($0) : nil } ?? "",
            cost: format.cost(row.cost),
            isPinned: row.isPinned
        )
    }
}
