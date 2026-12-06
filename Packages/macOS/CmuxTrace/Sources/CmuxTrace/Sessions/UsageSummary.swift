/// What the Usage menu shows: API-equivalent spend today, over the last 30 days and over
/// everything still on this Mac, each with its split between the two agents.
///
/// These are estimates from local transcripts priced at API rates, not a bill. "Total" covers
/// what the transcripts on disk hold: an agent that deletes old transcripts shortens it.
public struct UsageSummary: Sendable, Equatable {
    /// Spend over one period.
    public struct Period: Sendable, Equatable {
        /// Both agents together.
        public let total: PricedCost
        /// Each agent's part; an agent with no spend in the period is zero.
        public let byProvider: [SessionProvider: PricedCost]

        /// The part of one agent.
        public func cost(of provider: SessionProvider) -> PricedCost {
            byProvider[provider] ?? .zero
        }
    }

    /// Days the rolling window covers, today included.
    public static let windowDays = 30

    public let today: Period
    /// Today and the 29 days before it.
    public let lastThirtyDays: Period
    /// Every day with usage.
    public let allTime: Period
    /// The first day with usage, nil when there is none.
    public let firstDay: LocalDay?

    /// Sums a snapshot's daily spend.
    /// - Parameters:
    ///   - snapshot: The priced sessions.
    ///   - today: The current local day, in the zone the snapshot's days were computed in.
    public init(snapshot: SessionIndexSnapshot, today: LocalDay) {
        let windowStart = today.advanced(by: -(Self.windowDays - 1))
        self.today = Self.period(in: snapshot) { $0 == today }
        lastThirtyDays = Self.period(in: snapshot) { $0 >= windowStart && $0 <= today }
        allTime = Self.period(in: snapshot) { _ in true }
        firstDay = snapshot.costByDay.filter { $0.value.usd > 0 || !$0.value.isComplete }.keys.min()
    }

    /// The spend of the days a rule keeps.
    private static func period(in snapshot: SessionIndexSnapshot, keeping isIncluded: (LocalDay) -> Bool) -> Period {
        func sum(_ days: [LocalDay: PricedCost]) -> PricedCost {
            var total = PricedCost.zero
            for (day, cost) in days where isIncluded(day) { total.add(cost) }
            return total
        }
        var byProvider: [SessionProvider: PricedCost] = [:]
        for provider in SessionProvider.allCases {
            byProvider[provider] = sum(snapshot.costByDayByProvider[provider] ?? [:])
        }
        return Period(total: sum(snapshot.costByDay), byProvider: byProvider)
    }
}
