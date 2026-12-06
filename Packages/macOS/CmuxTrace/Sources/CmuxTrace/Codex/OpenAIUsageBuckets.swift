import Foundation

/// A rollout's usage, summed per model, request class and day.
///
/// Holds facts only; ``OpenAICostCalculator/price(_:)`` turns it into money with the current rate card.
public struct OpenAIUsageBuckets: Sendable, Hashable, Codable {
    /// What a bucket groups by.
    public struct Key: Sendable, Hashable, Codable {
        /// Rollout model slug, empty when the rollout never named one.
        public let model: String
        /// Where the usage stands against the long-context threshold.
        public let requestClass: OpenAIRequestClass
        /// Day of the records.
        public let day: UsageDay
    }

    /// Summed usage per bucket.
    public private(set) var usage: [Key: OpenAITokenUsage] = [:]
    /// Requests or unsplit batches recorded.
    public private(set) var requestCount = 0

    /// Creates empty buckets.
    public init() {}

    /// Whether nothing was recorded.
    public var isEmpty: Bool { requestCount == 0 }

    /// Adds one request or unsplit batch.
    /// - Returns: The bucket it was added to.
    @discardableResult
    mutating func add(_ tokens: OpenAITokenUsage, model: String, requestClass: OpenAIRequestClass, at date: Date, timeZone: TimeZone) -> Key {
        let key = Key(model: model, requestClass: requestClass, day: UsageDay(containing: date, in: timeZone))
        usage[key, default: .zero] += tokens
        requestCount += 1
        return key
    }

    /// Adds every bucket of another set.
    public mutating func merge(_ other: OpenAIUsageBuckets) {
        for (key, value) in other.usage {
            usage[key, default: .zero] += value
        }
        requestCount += other.requestCount
    }
}
