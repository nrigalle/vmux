public import Foundation

/// A terminal panel of a workspace in which cmux saw an agent.
public struct TraceAgentPanel: Sendable, Hashable {
    /// Panel id, the terminal's `CMUX_SURFACE_ID`.
    public let panelID: UUID
    /// Provider identities observed for this terminal; multiple candidates are unresolved.
    public let candidateProviders: Set<SessionProvider>
    /// Its unambiguous provider identity, never an arbitrary choice among stale records.
    public var provider: SessionProvider? {
        candidateProviders.count == 1 ? candidateProviders.first : nil
    }
    /// What the agent is doing.
    public let activity: TraceAgentActivity
    /// The name the person gave the terminal's tab, nil when it has none.
    public let title: String?
    /// Whether it is the workspace's focused terminal.
    public let isFocused: Bool

    /// Creates a panel value.
    public init(panelID: UUID, provider: SessionProvider, activity: TraceAgentActivity, title: String? = nil, isFocused: Bool = false) {
        self.panelID = panelID
        self.candidateProviders = [provider]
        self.activity = activity
        self.title = title
        self.isFocused = isFocused
    }

    /// Retain one uncertain terminal without claiming a provider, activity or session binding.
    public init(panelID: UUID, candidateProviders: Set<SessionProvider>, title: String? = nil, isFocused: Bool = false) {
        self.panelID = panelID
        self.candidateProviders = candidateProviders
        self.activity = .unknown
        self.title = title
        self.isFocused = isFocused
    }
}
