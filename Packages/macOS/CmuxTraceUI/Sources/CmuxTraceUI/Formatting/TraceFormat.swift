import CmuxTrace
import Foundation

/// Formats costs, token counts, durations and dates the way the sidebar shows them, in the user's locale.
struct TraceFormat {
    let locale: Locale
    let calendar: Calendar

    init(locale: Locale = .autoupdatingCurrent, calendar: Calendar = .autoupdatingCurrent) {
        self.locale = locale
        self.calendar = calendar
    }

    /// API-equivalent amount in US dollars; four decimals below one cent so small sessions do not read as free.
    func usd(_ amount: Double) -> String {
        let digits = amount > 0 && amount < 0.01 ? 4 : 2
        return amount.formatted(.currency(code: "USD").precision(.fractionLength(digits)).locale(locale))
    }

    /// A budget amount: whole dollars without cents.
    func budget(_ amount: Double) -> String {
        let digits = amount.rounded() == amount ? 0 : 2
        return amount.formatted(.currency(code: "USD").precision(.fractionLength(digits)).locale(locale))
    }

    /// A priced total, marked with an asterisk when it is only a lower bound.
    func cost(_ cost: PricedCost) -> String {
        usd(cost.usd) + (cost.isComplete ? "" : "*")
    }

    /// Token count in compact form: 950, 89.1K, 1.2M.
    func tokens(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(locale))
    }

    /// Duration with its two largest units: 42s, 15m 36s, 2h 5m; from an hour on, minutes are the
    /// smallest unit, so 21 hours and 36 seconds reads 21h 1m rather than skipping the minutes.
    func duration(_ seconds: TimeInterval) -> String {
        let rounded = max(0, seconds.rounded())
        let units: Set<Duration.UnitsFormatStyle.Unit> = rounded >= 3_600 ? [.days, .hours, .minutes] : [.minutes, .seconds]
        return Duration.seconds(rounded).formatted(.units(allowed: units, width: .narrow, maximumUnitCount: 2))
    }

    /// Time for today, day and month this year, month and year before.
    func shortDate(_ date: Date, now: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        }
        let style = calendar.isDate(date, equalTo: now, toGranularity: .year)
            ? Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
            : Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).year()
        return date.formatted(style)
    }

    /// When a run started: `Today 10:12`, `Yesterday 09:40`, then the day and time this year, the
    /// day and year before.
    func runStart(_ date: Date, now: Date) -> String {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        if calendar.isDate(date, inSameDayAs: now) {
            return String.localizedStringWithFormat(String(localized: "trace.format.today", defaultValue: "Today %@", bundle: .module), time)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String.localizedStringWithFormat(String(localized: "trace.format.yesterday", defaultValue: "Yesterday %@", bundle: .module), time)
        }
        let style = calendar.isDate(date, equalTo: now, toGranularity: .year)
            ? Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day().hour().minute()
            : Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day().year()
        return date.formatted(style)
    }

    /// A history day header: `Today`, `Yesterday`, then the weekday and date this year, the full
    /// date before.
    func dayTitle(_ day: Date, now: Date) -> String {
        if calendar.isDate(day, inSameDayAs: now) {
            return String(localized: "trace.format.todayTitle", defaultValue: "Today", bundle: .module)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return String(localized: "trace.format.yesterdayTitle", defaultValue: "Yesterday", bundle: .module)
        }
        let style = calendar.isDate(day, equalTo: now, toGranularity: .year)
            ? Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.wide).month(.abbreviated).day()
            : Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day().year()
        return day.formatted(style)
    }

    /// Path with the home folder written as `~`.
    func abbreviatedPath(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
