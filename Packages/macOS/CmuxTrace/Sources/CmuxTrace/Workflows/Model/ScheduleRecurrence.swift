/// When a schedule trigger fires. Calendar recurrences use the user's local time.
public enum ScheduleRecurrence: Sendable, Hashable {
    /// Every `everyMs` milliseconds, counted from when the trigger was armed; valid when a positive safe integer.
    case interval(everyMs: Double)
    /// Every day at `atMinute` minutes after local midnight.
    case daily(atMinute: Int)
    /// On the given weekdays (0 = Sunday … 6 = Saturday) at `atMinute`.
    case weekly(weekdays: [Int], atMinute: Int)
    /// On `day` of each month (the last day of shorter months) at `atMinute`.
    case monthly(day: Int, atMinute: Int)
}
