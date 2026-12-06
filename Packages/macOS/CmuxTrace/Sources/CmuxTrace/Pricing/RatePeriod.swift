public import Foundation

/// Rates that apply to usage recorded inside a half-open time window.
///
/// A nil ``start`` or ``end`` leaves that side open, so a single period with both bounds nil
/// covers every date. Periods let a rate card describe price changes without guessing which
/// rate applied to older transcripts.
public struct RatePeriod<Rates: Sendable & Hashable>: Sendable, Hashable {
    /// First instant the rates apply to, inclusive.
    public let start: Date?
    /// First instant the rates no longer apply to, exclusive.
    public let end: Date?
    /// The rates billed inside the window.
    public let rates: Rates

    /// Creates a period.
    /// - Parameters:
    ///   - start: Inclusive lower bound, or nil for no lower bound.
    ///   - end: Exclusive upper bound, or nil for no upper bound.
    ///   - rates: The rates billed inside the window.
    public init(start: Date? = nil, end: Date? = nil, rates: Rates) {
        self.start = start
        self.end = end
        self.rates = rates
    }

    /// Whether usage recorded at `date` falls inside the window.
    public func contains(_ date: Date) -> Bool {
        if let start, date < start { return false }
        if let end, date >= end { return false }
        return true
    }
}

extension Array {
    /// The rates of the first period containing `date`, or nil when none does.
    func rates<Rates>(at date: Date) -> Rates? where Element == RatePeriod<Rates> {
        first { $0.contains(date) }?.rates
    }

    /// Periods ending where a new price starts, followed by that price with no end.
    func replacing<Rates>(from start: Date, with rates: Rates) -> [RatePeriod<Rates>] where Element == RatePeriod<Rates> {
        var kept: [RatePeriod<Rates>] = []
        for period in self {
            if let periodStart = period.start, periodStart >= start { continue }
            if period.start == nil, start == .distantPast { continue }
            if let end = period.end, end <= start {
                kept.append(period)
            } else {
                kept.append(RatePeriod(start: period.start, end: start, rates: period.rates))
            }
        }
        kept.append(RatePeriod(start: start == .distantPast ? nil : start, end: nil, rates: rates))
        return kept
    }
}
