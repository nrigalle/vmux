import AppKit
import CmuxPanes
import SwiftUI

extension cmuxApp {
    /// View menu items for "New Column" / "New Row" and their left/up forms,
    /// right after Split Right / Split Down.
    @ViewBuilder
    func wholeSplitCommandButtons() -> some View {
        ForEach(AppDelegate.wholeSplitShortcutActions, id: \.0) { entry in
            splitCommandButton(title: entry.0.label, shortcut: menuShortcut(for: entry.0)) {
                _ = AppDelegate.shared?.performWholeSplitShortcut(
                    direction: entry.1,
                    preferredWindow: NSApp.keyWindow ?? NSApp.mainWindow
                )
            }
        }
    }
}
