/// Usage turned into money: the total, the split per local day, and the tokens behind it.
public struct PricedUsage: Sendable, Hashable {
    /// Spend over all usage.
    public private(set) var cost: PricedCost = .zero
    /// Spend per local day of the usage timestamps.
    public private(set) var costByDay: [LocalDay: PricedCost] = [:]
    /// Tokens over all usage.
    public private(set) var tokens = TokenTotals()
    /// Responses or requests behind the totals.
    public internal(set) var responseCount = 0

    /// Creates an empty value.
    public init() {}

    /// Adds one priced group of usage.
    /// - Parameters:
    ///   - usd: Its cost, or nil when it could not be priced.
    ///   - isExact: False when `usd` is only a lower bound.
    ///   - tokens: Its tokens.
    ///   - day: Local day it was recorded on.
    mutating func add(usd: Double?, isExact: Bool, tokens: TokenTotals, on day: LocalDay) {
        var entry = PricedCost.zero
        if let usd {
            entry.add(usd: usd, isExact: isExact)
        } else {
            entry.add(nil)
        }
        cost.add(entry)
        costByDay[day, default: .zero].add(entry)
        self.tokens += tokens
    }

    /// Adds another priced value.
    public mutating func merge(_ other: PricedUsage) {
        cost.add(other.cost)
        for (day, amount) in other.costByDay {
            costByDay[day, default: .zero].add(amount)
        }
        tokens += other.tokens
        responseCount += other.responseCount
    }

    /// Spend recorded on `day`, zero when none.
    public func cost(on day: LocalDay) -> PricedCost {
        costByDay[day] ?? .zero
    }
}
