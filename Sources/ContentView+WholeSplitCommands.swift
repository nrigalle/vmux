import AppKit
import CmuxCommandPalette
import CmuxPanes

/// Command Palette entries for "New Column" / "New Row" and their left/up forms.
extension ContentView {
    /// One palette command per whole-split action, with its direction words.
    static let wholeSplitPaletteCommands: [(commandId: String, action: KeyboardShortcutSettings.Action, direction: SplitDirection, keywords: [String])] = [
        ("palette.newColumn", .newColumn, .right, ["column", "right", "full", "height"]),
        ("palette.newRow", .newRow, .down, ["row", "down", "bottom", "full", "width"]),
        ("palette.newColumnLeft", .newColumnLeft, .left, ["column", "left", "full", "height"]),
        ("palette.newRowUp", .newRowUp, .up, ["row", "up", "top", "full", "width"]),
    ]

    func wholeSplitContributions(
        subtitle: @escaping (CommandPaletteContextSnapshot) -> String
    ) -> [CommandPaletteCommandContribution] {
        Self.wholeSplitPaletteCommands.map { command in
            CommandPaletteCommandContribution(
                commandId: command.commandId,
                title: { _ in command.action.label },
                subtitle: subtitle,
                keywords: ["new", "terminal", "split", "pane", "workspace", "whole"] + command.keywords,
                when: { $0.bool(CommandPaletteContextKeys.hasFocusedPanel) }
            )
        }
    }

    func registerWholeSplitHandlers(
        _ registry: inout CommandPaletteHandlerRegistry,
        preferredWindow: @escaping () -> NSWindow?
    ) {
        for command in Self.wholeSplitPaletteCommands {
            registry.register(commandId: command.commandId) {
                // A refusal already beeped and said why.
                _ = AppDelegate.shared?.performWholeSplitShortcut(
                    direction: command.direction,
                    preferredWindow: preferredWindow()
                )
            }
        }
    }

    /// The shortcut shown beside a whole-split palette command.
    static func wholeSplitShortcutAction(forCommandID commandId: String) -> KeyboardShortcutSettings.Action? {
        wholeSplitPaletteCommands.first { $0.commandId == commandId }?.action
    }
}
