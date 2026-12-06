/// Where a group of Codex usage stands against ``OpenAIRateCard/longContextThreshold``.
///
/// Decided while reading the rollout, from token counts alone, so usage can be re-priced later.
public enum OpenAIRequestClass: String, Sendable, Hashable, Codable {
    /// Requests each known to be at or under the threshold.
    case short
    /// One request above the threshold, billed entirely at long-context rates.
    case long
    /// Usage whose split into requests is unknown and whose input exceeds the threshold, so it may
    /// hide a long request. Priced at short rates as a lower bound.
    case unsplit

    /// The class of one request of known size.
    public init(request: OpenAITokenUsage) {
        self = request.input > OpenAIRateCard.longContextThreshold ? .long : .short
    }

    /// The class of usage spanning an unknown number of requests.
    public init(batch: OpenAITokenUsage) {
        self = batch.input > OpenAIRateCard.longContextThreshold ? .unsplit : .short
    }
}
