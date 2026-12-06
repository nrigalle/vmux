import Foundation

/// The content of a workspace's details popover.
struct WorkspaceDetailsValue: Equatable, Sendable {
    /// One agent running in the workspace.
    struct Agent: Identifiable, Equatable, Sendable {
        /// Terminal panel the agent runs in.
        let id: UUID
        let glyph: AgentGlyph.State
        /// Provider and session title.
        let name: String
        /// Short state word: Needs you, Running, Idle.
        let status: String
        /// Model, context use, duration and spend.
        let detail: String
        /// Whether the context use is high enough to warn about.
        let isContextHigh: Bool
    }

    let workspaceID: UUID
    let title: String
    /// Today's spend line, or a note that no agent ran today.
    let todaySummary: String
    /// Branch, pull request and ports, nil when unknown.
    let meta: String?
    let agents: [Agent]
}
