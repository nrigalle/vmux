import AppKit
import CmuxPanes

/// Keyboard and menu entry for "New Column" / "New Row" (item 32). The Dock
/// has its own split tree, so these actions always target the main workspace.
extension AppDelegate {
    /// Each whole-split action and the side its new pane goes.
    static let wholeSplitShortcutActions: [(KeyboardShortcutSettings.Action, SplitDirection)] = [
        (.newColumn, .right),
        (.newRow, .down),
        (.newColumnLeft, .left),
        (.newRowUp, .up),
    ]

    /// Adds a terminal column or row beside the whole tree of the window's
    /// selected workspace. Menu, shortcut and Command Palette call this.
    /// - Returns: Whether a terminal was created.
    @discardableResult
    func performWholeSplitShortcut(direction: SplitDirection, preferredWindow: NSWindow? = nil) -> Bool {
        let targetWindow = preferredWindow ?? shortcutRoutingActiveWindow
        guard let manager = synchronizeActiveMainWindowContext(preferredWindow: targetWindow)
            ?? activeTabManagerForCommands(preferredWindow: targetWindow) else {
            NSSound.beep()
            return false
        }
        let didCreate = manager.createWholeSplitOutcome(direction: direction).isAccepted
#if DEBUG
        cmuxDebugLog("shortcut.action name=wholeSplit direction=\(direction) result=\(didCreate ? 1 : 0)")
#endif
        return didCreate
    }

    /// Runs the whole-split action bound to `event`, if any.
    /// - Returns: Whether the event was one of these actions (and is consumed).
    func handleWholeSplitShortcut(event: NSEvent) -> Bool {
        for (action, direction) in Self.wholeSplitShortcutActions
        where matchConfiguredShortcut(event: event, action: action) {
            if shouldSuppressSplitShortcutForTransientTerminalFocusState(direction: direction) {
                return true
            }
            _ = performWholeSplitShortcut(
                direction: direction,
                preferredWindow: event.window ?? shortcutRoutingActiveWindow
            )
            return true
        }
        return false
    }
}
