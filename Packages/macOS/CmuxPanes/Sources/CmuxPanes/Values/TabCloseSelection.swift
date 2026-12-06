public import Bonsplit

/// Which tab a pane selects after one of its tabs closes.
public enum TabCloseSelection {
    /// The tab to select after `closing` leaves `tabs`, nil to leave the selection as it is.
    ///
    /// cmux's rule selects the next tab, else the previous one. A close the app makes on its
    /// own (`keepSelection`, e.g. a team member's pane after a let go) never moves the
    /// person's selected tab: closing a background tab selects nothing else (turn 73, D11).
    /// Closing the selected tab still needs a neighbour, so the pane shows something.
    public static func target(closing: TabID, tabs: [TabID], selected: TabID?, keepSelection: Bool) -> TabID? {
        if keepSelection, selected != closing { return nil }
        guard let index = tabs.firstIndex(of: closing) else { return nil }
        if index + 1 < tabs.count { return tabs[index + 1] }
        if index > 0 { return tabs[index - 1] }
        return nil
    }

    /// Whether the workspace re-applies focus after a close. An automatic close of a tab
    /// that did not hold the focus restores none: the current first responder survives, and
    /// re-applying the focused pane's tab could move typing from the hub or a terminal's Find
    /// (turn 74). Any other close restores as cmux always did.
    public static func restoresFocus(automatic: Bool, closedHeldFocus: Bool) -> Bool {
        !automatic || closedHeldFocus
    }
}
