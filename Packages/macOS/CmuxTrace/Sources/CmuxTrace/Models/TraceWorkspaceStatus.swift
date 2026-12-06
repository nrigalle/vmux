public import Foundation

/// The one line of state a workspace row shows under its title.
public enum TraceWorkspaceStatus: Sendable, Hashable {
    /// An agent is blocked on a person, with the latest notification when there is one.
    case needsInput(SessionProvider, detail: String?)
    /// An agent is working.
    case running(SessionProvider)
    /// A provider is present but its current activity is unconfirmed.
    case unknown(SessionProvider?)
    /// Agents are waiting for a prompt, the latest since `since`.
    case idle(SessionProvider, since: Date?)
    /// No agent: where the workspace is.
    case location(branch: String?, directory: String?)

    /// Whether the row should draw attention.
    public var isUrgent: Bool {
        if case .needsInput = self { return true }
        return false
    }

    /// The status of a workspace from its agents and their sessions.
    /// - Parameters:
    ///   - workspace: The workspace.
    ///   - lastActivity: Latest activity of the session running in a panel, when known.
    public init(workspace: TraceWorkspaceSnapshot, lastActivity: (UUID) -> Date?) {
        let panels = workspace.agentPanels
        if let panel = panels.first(where: { $0.activity == .needsInput }), let provider = panel.provider {
            self = .needsInput(provider, detail: workspace.latestNotificationText)
        } else if let panel = panels.first(where: { $0.activity == .running }), let provider = panel.provider {
            self = .running(provider)
        } else if let panel = panels.first(where: { $0.activity == .unknown }) {
            self = .unknown(panel.provider)
        } else if !panels.isEmpty {
            let latest = panels.max { (lastActivity($0.panelID) ?? .distantPast) < (lastActivity($1.panelID) ?? .distantPast) }
            let panel = latest ?? panels[0]
            if let provider = panel.provider {
                self = .idle(provider, since: lastActivity(panel.panelID))
            } else {
                self = .unknown(nil)
            }
        } else {
            self = .location(branch: workspace.gitBranch, directory: workspace.directory)
        }
    }
}
