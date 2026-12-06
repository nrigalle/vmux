import Foundation

/// A terminal a window's Trace layer should bring forward: a workflow session asked to be answered.
///
/// Posted as `.cmuxTraceRevealTerminal` with the window's `TabManager` as object.
struct CmuxTraceTerminalTarget: Sendable {
    /// The `userInfo` key carrying the target.
    static let userInfoKey = "cmuxTrace.terminalTarget"

    let workspaceID: UUID
    let panelID: UUID
}

extension Notification.Name {
    /// Shows the Terminals page, the target's workspace and its terminal.
    static let cmuxTraceRevealTerminal = Notification.Name("cmuxTrace.revealTerminal")
}
