/// The two pages of the sidebar.
public enum TracePage: String, Sendable, Hashable, Codable, CaseIterable {
    /// Workspaces and session history, with terminals in the main area.
    case terminals
    /// Workflows, with the block canvas in the main area.
    case workflows
}
