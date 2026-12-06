/// The panes of the dashboard's detail area.
enum SessionDetailTab: Hashable {
    /// Prompts, tool calls and compactions in order.
    case timeline
    /// Calls per tool.
    case tools
    /// Files the session edited, with their recorded edits.
    case files
}
