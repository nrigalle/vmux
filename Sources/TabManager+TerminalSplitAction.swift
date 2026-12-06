import AppKit
import Bonsplit
import CmuxPanes
import CmuxProductAnalytics
import Foundation

/// Preserves asynchronous acceptance through the shared terminal split action.
@MainActor
extension TabManager {
    func createSplitOutcome(direction: SplitDirection) -> TerminalPanelCreationOutcome {
        AppDelegate.shared?.leaveChiefHome(in: self)
        guard let selectedTabId,
              let workspace = tabs.first(where: { $0.id == selectedTabId }),
              let panelID = workspace.focusedPanelId else { return .failed }
        return createSplitOutcome(tabId: selectedTabId, surfaceId: panelID, direction: direction)
    }

    func createSplitOutcome(
        tabId: UUID,
        surfaceId: UUID,
        direction: SplitDirection,
        focus: Bool = true
    ) -> TerminalPanelCreationOutcome {
        guard let workspace = tabs.first(where: { $0.id == tabId }) else { return .failed }
        // Keyboard and menu actions identify the focused terminal surface.
        // A projected tmux pane is owned by its mirror, outside workspace.panels.
        // Route to that exact pane instead of rejecting it or splitting its
        // container's currently active pane.
        if let remotePane = workspace.remoteTmuxControlPane(surfaceID: surfaceId) {
            workspace.clearSplitZoom()
            sentryBreadcrumb("split.create", data: ["direction": String(describing: direction)])
            let accepted = remotePane.owner.requestSplit(
                fromPane: remotePane.pane.tmuxPaneID,
                vertical: direction.orientation == .vertical,
                focusIntent: focus ? .focusCreatedPane : .preserveActivePane,
                insertBefore: direction.insertFirst,
                shellCommand: nil,
                workingDirectory: nil
            )
            if accepted { ProductAnalytics.app.featureUsed(.split) }
            return accepted ? .routedToRemote : .failed
        }
        guard workspace.panels[surfaceId] != nil else { return .failed }
        workspace.clearSplitZoom()
        sentryBreadcrumb("split.create", data: ["direction": String(describing: direction)])
        let outcome = workspace.newTerminalSplitOutcome(
            from: surfaceId,
            orientation: direction.orientation,
            insertFirst: direction.insertFirst,
            focus: focus,
            honorsGhosttySplitInheritance: true
        )
        if let panel = outcome.panel {
            workspace.equalizeSplitsAfterCreatingSplitIfEnabled(newPanelId: panel.id)
            ProductAnalytics.app.featureUsed(.split)
        } else if case .routedToRemote = outcome {
            ProductAnalytics.app.featureUsed(.split)
        } else if case .noSpace = outcome {
            // Shortcut, menu, palette and Ghostty split actions all land here:
            // a split with no room for another pane beeps instead of doing
            // nothing silently (#15371).
            NSSound.beep()
        }
        return outcome
    }

    /// "New Column" / "New Row" (and their left/up forms) for the selected
    /// workspace: a terminal beside the whole split tree, whatever pane has
    /// focus. Shortcut, menu, pane context menu and Command Palette land here.
    func createWholeSplitOutcome(direction: SplitDirection) -> TerminalPanelCreationOutcome {
        guard let selectedTabId,
              let workspace = tabs.first(where: { $0.id == selectedTabId }),
              let panelID = workspace.focusedPanelId else { return .failed }
        return createWholeSplitOutcome(tabId: selectedTabId, surfaceId: panelID, direction: direction)
    }

    /// Creates a whole-workspace split from `surfaceId`'s workspace. The
    /// surface only lends its directory and connection to the new terminal.
    /// A refusal beeps and says why; nothing is created or resized.
    func createWholeSplitOutcome(
        tabId: UUID,
        surfaceId: UUID,
        direction: SplitDirection,
        focus: Bool = true
    ) -> TerminalPanelCreationOutcome {
        guard let workspace = tabs.first(where: { $0.id == tabId }),
              workspace.panels[surfaceId] != nil else { return .failed }
        sentryBreadcrumb("split.create", data: ["direction": String(describing: direction), "whole": "1"])
        let outcome = workspace.newTerminalSplitOutcome(
            from: surfaceId,
            orientation: direction.orientation,
            insertFirst: direction.insertFirst,
            focus: focus,
            wholeWorkspace: true
        )
        switch outcome {
        case .noSpace:
            NSSound.beep()
            WholeSplitRefusalNotice.present(
                Workspace.wholeSplitNoRoomMessage(orientation: direction.orientation),
                in: window ?? NSApp.keyWindow ?? NSApp.mainWindow
            )
        case .failed:
            NSSound.beep()
        case .created, .routedToRemote:
            break
        }
        return outcome
    }

    /// Adds a terminal pane from the focused panel and arranges the
    /// workspace in Zellij's default tiling, the cmux-tui Alt-n behavior.
    /// Remote tmux mirrors and Cloud panes keep their own layout owner, so
    /// they receive an ordinary split right.
    func createAutoLayoutPaneOutcome(
        tabId: UUID,
        surfaceId: UUID,
        focus: Bool = true
    ) -> TerminalPanelCreationOutcome {
        guard let workspace = tabs.first(where: { $0.id == tabId }),
              workspace.panels[surfaceId] != nil else { return .failed }
        sentryBreadcrumb("split.create", data: ["direction": "autoLayout"])
        return workspace.newTerminalSplitOutcome(
            from: surfaceId,
            orientation: .horizontal,
            focus: focus,
            autoLayout: true,
            honorsGhosttySplitInheritance: true
        )
    }

    func createAutoLayoutPaneOutcome() -> TerminalPanelCreationOutcome {
        guard let selectedTabId,
              let workspace = tabs.first(where: { $0.id == selectedTabId }),
              let panelID = workspace.focusedPanelId else { return .failed }
        return createAutoLayoutPaneOutcome(tabId: selectedTabId, surfaceId: panelID)
    }
}
