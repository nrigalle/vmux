import AppKit
import Bonsplit
import CmuxPanes
import Foundation

/// "New Column" and "New Row": a pane beside the whole split tree,
/// full height or full width, whatever pane has focus. Every entry point
/// (menu, shortcut, pane context menu, Command Palette, `surface.split` with
/// `whole`, a tab dropped on a workspace edge) goes through this file, so the
/// size rule and the refusal are the same everywhere.
extension Workspace {
    /// The text shown when a whole split has no room. Nothing was changed.
    static func wholeSplitNoRoomMessage(orientation: SplitOrientation) -> String {
        switch orientation {
        case .horizontal:
            return String(
                localized: "split.whole.noRoom.column",
                defaultValue: "Not enough room for a column. Widen the window or close a pane."
            )
        case .vertical:
            return String(
                localized: "split.whole.noRoom.row",
                defaultValue: "Not enough room for a row. Make the window taller or close a pane."
            )
        }
    }

    /// Plans a whole split from bonsplit's current layout: the divider position
    /// for `splitRoot`, or `.noSpace`. Pure: it reads the tree and changes nothing.
    func wholeSplitPlan(orientation: SplitOrientation, insertFirst: Bool) -> WholeSplitPlan {
        let minimum = splitMinimumPaneSize
        let configuration = bonsplitController.configuration
        let range = configuration.dividerPositionRange
        return bonsplitController.treeSnapshot().wholeSplitPlan(
            orientation: orientation.rawValue,
            insertFirst: insertFirst,
            minimumExtent: Double(orientation == .horizontal ? minimum.width : minimum.height),
            dividerThickness: Double(configuration.appearance.dividerThickness),
            dividerPositionRange: Double(range.lowerBound)...Double(range.upperBound)
        )
    }

    /// Whether a whole split can run here at all. Canvas workspaces place panes
    /// freely, a remote tmux mirror's layout belongs to tmux, and a Cloud pane
    /// creates its terminals on the remote side: none of them has a local tree
    /// to put a column beside.
    func supportsWholeSplit(sourcePanelId: UUID?) -> Bool {
        guard layoutMode != .canvas, !isRemoteTmuxMirror else { return false }
        if let sourcePanelId, cloudTerminalSourcePlacement(forPanel: sourcePanelId) != nil {
            return false
        }
        return true
    }

    /// Creates a terminal in a new full-height column or full-width row.
    ///
    /// `panelId` is only the source of inherited context (directory, remote
    /// connection, font): the new pane goes beside the whole tree. The plan runs
    /// first, so `.noSpace` leaves the layout, zoom and every terminal as they
    /// were. A planned split leaves zoom (bonsplit's `splitRoot` clears it) and
    /// does not equalize any leaf.
    func newTerminalWholeSplitOutcome(
        from panelId: UUID,
        orientation: SplitOrientation,
        insertFirst: Bool,
        focus: Bool,
        workingDirectory: String?,
        initialCommand: String?, initialInput: String?,
        tmuxStartCommand: String?,
        startupEnvironment: [String: String],
        remotePTYSessionID: String?,
        suppressWorkspaceRemoteStartupCommand: Bool,
        allowTextBoxFocusDefault: Bool,
        honorsGhosttySplitInheritance: Bool,
        inheritStartupWork: Bool
    ) -> TerminalPanelCreationOutcome {
        guard panels[panelId] != nil, supportsWholeSplit(sourcePanelId: panelId) else { return .failed }
        guard case .fits(let position) = wholeSplitPlan(orientation: orientation, insertFirst: insertFirst) else {
            return .noSpace
        }
        guard let panel = newTerminalSplitLocal(
            from: panelId,
            orientation: orientation,
            insertFirst: insertFirst,
            focus: focus,
            workingDirectory: workingDirectory,
            initialCommand: initialCommand, initialInput: initialInput,
            tmuxStartCommand: tmuxStartCommand,
            startupEnvironment: startupEnvironment,
            initialDividerPosition: CGFloat(position),
            remotePTYSessionID: remotePTYSessionID,
            suppressWorkspaceRemoteStartupCommand: suppressWorkspaceRemoteStartupCommand,
            allowTextBoxFocusDefault: allowTextBoxFocusDefault,
            autoLayout: false,
            honorsGhosttySplitInheritance: honorsGhosttySplitInheritance,
            inheritStartupWork: inheritStartupWork,
            wholeWorkspace: true
        ) else { return .failed }
        return .created(panel)
    }

    /// Runs a `splitRoot` call as a whole-workspace split: the plan already
    /// measured the whole tree, so bonsplit's per-pane space veto and room
    /// borrowing are skipped, and the split projection does not treat the
    /// first pane as the split's container.
    func withWholeWorkspaceSplit<Result>(_ body: () -> Result) -> Result {
        let previous = isWholeWorkspaceSplitInProgress
        isWholeWorkspaceSplitInProgress = true
        defer { isWholeWorkspaceSplitInProgress = previous }
        return withSplitSpaceAdmissionBypass(body)
    }

    /// Whether `tabId` can move to a whole edge, and where the divider goes.
    ///
    /// `.notApplicable` when the tab is not in this workspace, it is the only
    /// tab of the only pane (the move would rebuild that pane), or the
    /// workspace has no local split tree; `.noRoom` when the layout cannot fit
    /// it. A pane whose only tab is the one moving will close, so the plan
    /// counts the tree without it while keeping the workspace's full extent:
    /// two columns can swap in a window too narrow for three.
    func wholeEdgeMoveVerdict(
        _ tabId: TabID,
        orientation: SplitOrientation,
        insertFirst: Bool
    ) -> WholeEdgeDropBand.MoveVerdict {
        let controller = bonsplitController
        guard let sourcePane = controller.allPaneIds.first(where: { pane in
            controller.tabs(inPane: pane).contains { $0.id == tabId }
        }) else { return .notApplicable }
        guard supportsWholeSplit(sourcePanelId: panelIdFromSurfaceId(tabId)) else { return .notApplicable }
        let emptiesSourcePane = controller.tabs(inPane: sourcePane).count == 1
        if controller.allPaneIds.count == 1, emptiesSourcePane {
            return .notApplicable
        }
        let minimum = splitMinimumPaneSize
        let configuration = controller.configuration
        let range = configuration.dividerPositionRange
        let plan = controller.treeSnapshot().wholeSplitPlan(
            orientation: orientation.rawValue,
            insertFirst: insertFirst,
            minimumExtent: Double(orientation == .horizontal ? minimum.width : minimum.height),
            dividerThickness: Double(configuration.appearance.dividerThickness),
            dividerPositionRange: Double(range.lowerBound)...Double(range.upperBound),
            removingPaneId: emptiesSourcePane ? sourcePane.id.uuidString : nil
        )
        guard case .fits(let position) = plan else { return .noRoom }
        return .fits(dividerPosition: position)
    }

    /// Moves an existing tab of this workspace into a new full-height column or
    /// full-width row (a tab dropped on the workspace's outer edge).
    ///
    /// The tab keeps its identity, so its terminal and any agent in it keep
    /// running. `splitRoot` only takes a fresh tab, so the new pane is made with
    /// an unbound placeholder, the tab moves in, then the placeholder closes.
    /// If the move fails, the new pane closes and zoom comes back: the tree is
    /// the one before. A pane's only tab leaves that pane, which bonsplit closes.
    ///
    /// - Returns: `false`, with nothing changed, when the tab is not in this
    ///   workspace, the move would rebuild the same single pane, the layout has
    ///   no room, or the workspace does not support whole splits.
    @discardableResult
    func moveTabToWholeEdge(
        _ tabId: TabID,
        orientation: SplitOrientation,
        insertFirst: Bool
    ) -> Bool {
        let controller = bonsplitController
        guard case .fits(let position) = wholeEdgeMoveVerdict(
            tabId,
            orientation: orientation,
            insertFirst: insertFirst
        ) else { return false }

        let zoomedPaneBefore = controller.zoomedPaneId
        let placeholder = Bonsplit.Tab(title: "")
        isProgrammaticSplit = true
        let newPane = withWholeWorkspaceSplit {
            controller.splitRoot(
                orientation: orientation,
                withTab: placeholder,
                insertFirst: insertFirst,
                initialDividerPosition: CGFloat(position)
            )
        }
        isProgrammaticSplit = false
        guard let newPane else { return false }

        guard controller.moveTab(tabId, toPane: newPane, atIndex: nil) else {
            // Roll back: closing the placeholder pane collapses the root split
            // and leaves the previous tree, divider positions included.
            _ = controller.closePane(newPane)
            if let zoomedPaneBefore, controller.allPaneIds.contains(zoomedPaneBefore) {
                _ = controller.togglePaneZoom(inPane: zoomedPaneBefore)
            }
            return false
        }
        _ = controller.closeTab(placeholder.id)
        if controller.selectedTab(inPane: newPane)?.id != tabId {
            controller.selectTab(tabId)
        }
        return true
    }
}
