public import Foundation

extension Date {
    /// Midnight UTC of a proleptic Gregorian civil date, computed without a calendar lookup.
    ///
    /// Used for rate-card boundaries, which vendors publish as UTC days.
    /// - Parameters:
    ///   - year: Four-digit year.
    ///   - month: Month, 1 through 12.
    ///   - day: Day of the month, 1 through 31.
    public init(utcYear year: Int, month: Int, day: Int) {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * ((month + 9) % 12) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let daysSinceEpoch = era * 146_097 + dayOfEra - 719_468
        self.init(timeIntervalSince1970: TimeInterval(daysSinceEpoch) * 86_400)
    }
}
