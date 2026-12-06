import Foundation

/// A transcript's Claude usage, summed per model, billing class and day.
///
/// Holds facts only; ``ClaudeCostCalculator/price(_:)`` turns it into money with whatever rate card is
/// current, so a price update never requires reading transcripts again.
public struct ClaudeUsageBuckets: Sendable, Hashable, Codable {
    /// What a bucket groups by.
    public struct Key: Sendable, Hashable, Codable {
        /// Transcript model id.
        public let model: String
        /// Rate-selecting attributes.
        public let billing: ClaudeBillingClass
        /// Day of the records.
        public let day: UsageDay
    }

    /// Summed counts per bucket.
    public private(set) var counts: [Key: ClaudeTokenCounts] = [:]
    /// Responses recorded.
    public private(set) var responseCount = 0

    /// Creates empty buckets.
    public init() {}

    /// Whether no response was recorded.
    public var isEmpty: Bool { responseCount == 0 }

    /// Adds one response.
    /// - Parameters:
    ///   - usage: The response's final usage.
    ///   - model: Transcript model id.
    ///   - date: When the response was recorded.
    ///   - timeZone: Zone of the local day.
    mutating func add(_ usage: ClaudeTokenUsage, model: String, at date: Date, timeZone: TimeZone) {
        let key = Key(model: model, billing: ClaudeBillingClass(usage), day: UsageDay(containing: date, in: timeZone))
        counts[key, default: ClaudeTokenCounts()] += usage.counts
        responseCount += 1
    }

    /// Adds every bucket of another set.
    public mutating func merge(_ other: ClaudeUsageBuckets) {
        for (key, value) in other.counts {
            counts[key, default: ClaudeTokenCounts()] += value
        }
        responseCount += other.responseCount
    }
}
