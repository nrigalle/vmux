public import Foundation

/// A consistent view of every indexed session, published after each refresh.
public struct SessionIndexSnapshot: Sendable, Equatable {
    /// Sessions a person can resume, newest activity first.
    public let sessions: [SessionSummary]
    /// Spend per local day over all usage, including sessions hidden from the list
    /// (non-interactive Codex runs, orphaned subagents).
    public let costByDay: [LocalDay: PricedCost]
    /// The same spend split by the agent that made it; the two add up to ``costByDay``.
    public let costByDayByProvider: [SessionProvider: [LocalDay: PricedCost]]
    /// Whether the first full scan has finished; before that the lists are partial.
    public let isComplete: Bool
    /// When the snapshot was built.
    public let builtAt: Date

    /// Creates a snapshot.
    public init(
        sessions: [SessionSummary],
        costByDay: [LocalDay: PricedCost],
        costByDayByProvider: [SessionProvider: [LocalDay: PricedCost]] = [:],
        isComplete: Bool,
        builtAt: Date
    ) {
        self.sessions = sessions
        self.costByDay = costByDay
        self.costByDayByProvider = costByDayByProvider
        self.isComplete = isComplete
        self.builtAt = builtAt
    }

    /// An empty, incomplete snapshot.
    public static let empty = SessionIndexSnapshot(sessions: [], costByDay: [:], isComplete: false, builtAt: .distantPast)

    /// Spend recorded on `day` across all sessions.
    public func cost(on day: LocalDay) -> PricedCost {
        costByDay[day] ?? .zero
    }
}
