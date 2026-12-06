import Foundation

/// Prices the feed reported that the bundled cards did not already say, each with the day it was first seen.
///
/// A change is dated from the fetch that first saw it: usage from that UTC day on uses the new price.
/// A model the bundled cards do not know is recorded from `Date.distantPast`, since it could not have
/// been billed at any other price.
struct FeedRateObservations: Sendable, Codable, Equatable {
    struct ClaudeChange: Sendable, Codable, Equatable {
        let since: Date
        let rates: ClaudeTokenRates
    }

    struct OpenAIChange: Sendable, Codable, Equatable {
        let since: Date
        let standard: OpenAITokenRates
        let longContext: OpenAITokenRates?
    }

    var claude: [String: [ClaudeChange]] = [:]
    var openAI: [String: [OpenAIChange]] = [:]
    /// Entity tag of the last feed body, for conditional requests.
    var entityTag: String?
    /// Last time the feed was fetched or confirmed unchanged.
    var checkedAt: Date?
}
