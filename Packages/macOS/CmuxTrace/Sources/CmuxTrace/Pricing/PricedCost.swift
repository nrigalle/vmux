/// A running API-equivalent total and whether every contribution to it was priced exactly.
public struct PricedCost: Sendable, Hashable, Codable {
    /// Sum of every priced contribution, in USD. A lower bound when ``isComplete`` is false.
    public private(set) var usd: Double
    /// False once any contribution could not be priced from published rates.
    public private(set) var isComplete: Bool

    /// Creates a total.
    /// - Parameters:
    ///   - usd: Amount in USD.
    ///   - isComplete: Whether the amount covers all usage.
    public init(usd: Double = 0, isComplete: Bool = true) {
        self.usd = usd
        self.isComplete = isComplete
    }

    /// A complete total of zero.
    public static let zero = PricedCost()

    /// Adds one priced contribution; nil marks the total partial without changing the amount.
    public mutating func add(_ amount: Double?) {
        guard let amount else {
            isComplete = false
            return
        }
        usd += amount
    }

    /// Adds another total, keeping it partial if either side is.
    public mutating func add(_ other: PricedCost) {
        usd += other.usd
        isComplete = isComplete && other.isComplete
    }

    /// Adds an amount that may be a lower bound.
    public mutating func add(usd amount: Double, isExact: Bool) {
        usd += amount
        isComplete = isComplete && isExact
    }

    /// The sum of two totals.
    public static func + (lhs: PricedCost, rhs: PricedCost) -> PricedCost {
        var sum = lhs
        sum.add(rhs)
        return sum
    }
}
