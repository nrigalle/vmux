public import Foundation

/// Keeps the rate cards current from LiteLLM's public price table, the source community cost trackers use.
///
/// The bundled, hand-verified cards stay the base. A daily conditional request fetches the table; any
/// price that differs from the cards is stored as a dated change, and models the cards do not know are
/// added. Offline, the stored changes still apply, so prices never fall back to older values.
public actor RateCardFeed {
    /// LiteLLM's model price table.
    public static let defaultSource = URL(string: "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json")!

    private let storeURL: URL
    private let source: URL
    private let session: URLSession
    private let now: @Sendable () -> Date
    private let merger = RateCardMerger(bundledClaude: .published, bundledOpenAI: .published)
    private var observations: FeedRateObservations

    /// Creates a feed.
    /// - Parameters:
    ///   - storeURL: File keeping the observed changes between launches.
    ///   - source: Price table URL.
    ///   - session: URL session for the request.
    ///   - now: Clock, injectable for tests.
    public init(storeURL: URL, source: URL = RateCardFeed.defaultSource, session: URLSession = .shared, now: @escaping @Sendable () -> Date = { Date() }) {
        self.storeURL = storeURL
        self.source = source
        self.session = session
        self.now = now
        observations = (try? Data(contentsOf: storeURL)).flatMap { try? JSONDecoder().decode(FeedRateObservations.self, from: $0) }
            ?? FeedRateObservations()
    }

    /// The bundled cards with every stored change applied.
    public func cards() -> (claude: ClaudeRateCard, openAI: OpenAIRateCard) {
        merger.cards(with: observations)
    }

    /// Fetches the table when the last check is older than `interval`, recording any price change.
    /// - Returns: Whether the cards changed.
    @discardableResult
    public func refreshIfDue(interval: TimeInterval = 86_400) async -> Bool {
        let current = now()
        if let checkedAt = observations.checkedAt, current.timeIntervalSince(checkedAt) < interval { return false }

        var request = URLRequest(url: source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        if let entityTag = observations.entityTag { request.setValue(entityTag, forHTTPHeaderField: "If-None-Match") }
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { return false }

        var updated = observations
        updated.checkedAt = current
        var changed = false
        if http.statusCode == 200, let entries = try? JSONDecoder().decode([String: LiteLLMPriceEntry].self, from: data) {
            let day = Date(timeIntervalSince1970: (current.timeIntervalSince1970 / 86_400).rounded(.down) * 86_400)
            changed = merger.observe(entries, on: day, into: &updated)
            updated.entityTag = http.value(forHTTPHeaderField: "ETag")
        } else if http.statusCode != 304 {
            return false
        }
        observations = updated
        try? persist()
        return changed
    }

    private func persist() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(observations).write(to: storeURL, options: .atomic)
    }
}
