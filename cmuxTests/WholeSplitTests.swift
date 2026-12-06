import AppKit
import Bonsplit
import CmuxPanes
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

/// "New Column" / "New Row": a terminal beside the whole split tree,
/// full height or full width, whatever pane has focus. The shapes and sizes
/// are read from bonsplit's layout after each action.
@Suite("Whole workspace split", .serialized)
@MainActor
struct WholeSplitTests {
    private func workspace(width: CGFloat = 1200, height: CGFloat = 800) -> Workspace {
        let workspace = Workspace()
        workspace.bonsplitController.setContainerFrame(CGRect(x: 0, y: 0, width: width, height: height))
        return workspace
    }

    private func split(_ workspace: Workspace, _ direction: SplitDirection) throws -> TerminalPanel {
        let source = try #require(workspace.focusedPanelId)
        return try #require(workspace.newTerminalSplitOutcome(
            from: source,
            orientation: direction.orientation,
            insertFirst: direction.insertFirst
        ).panel)
    }

    private func whole(_ workspace: Workspace, _ direction: SplitDirection) -> TerminalPanelCreationOutcome {
        guard let source = workspace.focusedPanelId else { return .failed }
        return workspace.newTerminalSplitOutcome(
            from: source,
            orientation: direction.orientation,
            insertFirst: direction.insertFirst,
            wholeWorkspace: true
        )
    }

    private func frame(of panel: UUID, in workspace: Workspace) throws -> PixelRect {
        let pane = try #require(workspace.paneId(forPanelId: panel))
        return try #require(workspace.bonsplitController.layoutSnapshot().panes.first {
            $0.paneId == pane.id.uuidString
        }).frame
    }

    private func rootOrientation(_ workspace: Workspace) -> String? {
        guard case .split(let root) = workspace.bonsplitController.treeSnapshot() else { return nil }
        return root.orientation
    }

    @Test func aNewColumnBesideTwoRowsHasTheFullHeightAndTheFocus() throws {
        let workspace = workspace()
        defer { workspace.teardownAllPanels() }
        let top = try #require(workspace.focusedPanelId)
        let bottom = try split(workspace, .down)

        let column = try #require(whole(workspace, .right).panel)

        #expect(rootOrientation(workspace) == "horizontal")
        let columnFrame = try frame(of: column.id, in: workspace)
        #expect(columnFrame.height == 800)
        #expect(abs(columnFrame.width - 600) < 0.5)
        #expect(abs(try frame(of: top, in: workspace).width - 600) < 0.5)
        #expect(abs(try frame(of: bottom.id, in: workspace).width - 600) < 0.5)
        #expect(workspace.focusedPanelId == column.id)
    }

    @Test func aFourthColumnTakesAQuarterAndKeepsTheOtherColumnsProportions() throws {
        let workspace = workspace()
        defer { workspace.teardownAllPanels() }
        let a = try #require(workspace.focusedPanelId)
        let b = try split(workspace, .right)
        let c = try split(workspace, .right)
        guard case .split(let root) = workspace.bonsplitController.treeSnapshot(),
              case .split(let inner) = root.second else {
            Issue.record("expected three nested columns")
            return
        }
        _ = workspace.bonsplitController.setDividerPosition(0.5, forSplit: try #require(UUID(uuidString: root.id)))
        _ = workspace.bonsplitController.setDividerPosition(0.6, forSplit: try #require(UUID(uuidString: inner.id)))
        let before = try [a, b.id, c.id].map { try frame(of: $0, in: workspace).width }

        let d = try #require(whole(workspace, .right).panel)

        #expect(abs(try frame(of: d.id, in: workspace).width - 300) < 0.5)
        let after = try [a, b.id, c.id].map { try frame(of: $0, in: workspace).width }
        for (old, new) in zip(before, after) {
            #expect(abs(new - old * 0.75) < 0.5, "width \(old) became \(new)")
        }
    }

    @Test func aNewRowUnderColumnsWithRowsHasTheFullWidth() throws {
        let workspace = workspace()
        defer { workspace.teardownAllPanels() }
        let left = try #require(workspace.focusedPanelId)
        let right = try split(workspace, .right)
        workspace.focusPanel(left)
        _ = try split(workspace, .down)

        let row = try #require(whole(workspace, .down).panel)

        #expect(rootOrientation(workspace) == "vertical")
        let rowFrame = try frame(of: row.id, in: workspace)
        #expect(rowFrame.width == 1200)
        #expect(abs(rowFrame.height - 400) < 0.5)
        #expect(abs(try frame(of: right.id, in: workspace).height - 400) < 0.5)
    }

    @Test func leftAndUpPutTheNewPaneFirst() throws {
        let workspace = workspace()
        defer { workspace.teardownAllPanels() }
        _ = try split(workspace, .right)

        let left = try #require(whole(workspace, .left).panel)
        let leftFrame = try frame(of: left.id, in: workspace)
        #expect(leftFrame.x == 0)
        #expect(abs(leftFrame.width - 400) < 0.5)
        #expect(leftFrame.height == 800)

        let top = try #require(whole(workspace, .up).panel)
        let topFrame = try frame(of: top.id, in: workspace)
        #expect(topFrame.y == 0)
        #expect(topFrame.width == 1200)
        #expect(abs(topFrame.height - 400) < 0.5)
    }

    @Test func aZoomedPaneIsLeftForTheNewColumn() throws {
        let workspace = workspace()
        defer { workspace.teardownAllPanels() }
        let first = try #require(workspace.focusedPanelId)
        _ = try split(workspace, .right)
        #expect(workspace.toggleSplitZoom(panelId: first))
        #expect(workspace.bonsplitController.isSplitZoomed)

        let column = try #require(whole(workspace, .right).panel)

        #expect(!workspace.bonsplitController.isSplitZoomed)
        #expect(workspace.bonsplitController.allPaneIds.count == 3)
        #expect(workspace.focusedPanelId == column.id)
    }

    @Test func aRefusedColumnLeavesTheLayoutZoomAndTerminalsUnchanged() throws {
        let workspace = workspace(width: 400)
        defer { workspace.teardownAllPanels() }
        let first = try #require(workspace.focusedPanelId)
        _ = try split(workspace, .right)
        #expect(workspace.toggleSplitZoom(panelId: first))
        let treeBefore = workspace.bonsplitController.treeSnapshot()
        let panelsBefore = Set(workspace.panels.keys)
        let focusedBefore = workspace.focusedPanelId
#if DEBUG
        var constructed = 0
        workspace.debugTerminalSplitPanelConstructionProbe = { _, _ in constructed += 1 }
#endif

        let outcome = whole(workspace, .right)

        guard case .noSpace = outcome else {
            Issue.record("expected a refused column, got \(outcome)")
            return
        }
        #expect(workspace.bonsplitController.treeSnapshot() == treeBefore)
        #expect(Set(workspace.panels.keys) == panelsBefore)
        #expect(workspace.focusedPanelId == focusedBefore)
        #expect(workspace.bonsplitController.isSplitZoomed)
#if DEBUG
        #expect(constructed == 0, "a refused column must not construct or start a terminal")
#endif
        // The same window still has room for a row.
        #expect(whole(workspace, .down).panel != nil)
    }

    @Test func movingAPanesOnlyTabToTheBottomEdgeKeepsItsTerminal() throws {
        let workspace = workspace()
        defer { workspace.teardownAllPanels() }
        let left = try #require(workspace.focusedPanelId)
        let right = try split(workspace, .right)
        workspace.focusPanel(left)
        _ = try split(workspace, .down)
        let rightTab = try #require(workspace.surfaceIdFromPanelId(right.id))
        let rightPaneBefore = try #require(workspace.paneId(forPanelId: right.id))

        #expect(workspace.moveTabToWholeEdge(rightTab, orientation: .vertical, insertFirst: false))

        // The same panel object lives on in a new full-width row; its old pane is gone.
        #expect(workspace.panels[right.id] as? TerminalPanel === right)
        let rowPane = try #require(workspace.paneId(forPanelId: right.id))
        #expect(rowPane != rightPaneBefore)
        #expect(!workspace.bonsplitController.allPaneIds.contains(rightPaneBefore))
        #expect(workspace.bonsplitController.tabs(inPane: rowPane).map(\.id) == [rightTab])
        #expect(rootOrientation(workspace) == "vertical")
        let rowFrame = try frame(of: right.id, in: workspace)
        #expect(rowFrame.width == 1200)
        #expect(abs(rowFrame.y + rowFrame.height - 800) < 0.5)
        // No placeholder tab is left anywhere.
        for pane in workspace.bonsplitController.allPaneIds {
            for tab in workspace.bonsplitController.tabs(inPane: pane) {
                #expect(workspace.panelIdFromSurfaceId(tab.id) != nil)
            }
        }
    }

    @Test func movingTheOnlyTabOfTheOnlyPaneChangesNothing() throws {
        let workspace = workspace()
        defer { workspace.teardownAllPanels() }
        let only = try #require(workspace.focusedPanelId)
        let tab = try #require(workspace.surfaceIdFromPanelId(only))
        let treeBefore = workspace.bonsplitController.treeSnapshot()

        #expect(!workspace.moveTabToWholeEdge(tab, orientation: .horizontal, insertFirst: false))
        #expect(workspace.bonsplitController.treeSnapshot() == treeBefore)
    }

    @Test func aRefusedEdgeDropLeavesTheTabWhereItWas() throws {
        let workspace = workspace(width: 400)
        defer { workspace.teardownAllPanels() }
        _ = try split(workspace, .right)
        let pane = try #require(workspace.bonsplitController.focusedPaneId)
        // A second tab keeps the pane alive, so its room stays taken.
        let moved = try #require(workspace.newTerminalSurface(inPane: pane, focus: false))
        let tab = try #require(workspace.surfaceIdFromPanelId(moved.id))
        let treeBefore = workspace.bonsplitController.treeSnapshot()

        #expect(workspace.wholeEdgeMoveVerdict(tab, orientation: .horizontal, insertFirst: true) == .noRoom)
        #expect(!workspace.moveTabToWholeEdge(tab, orientation: .horizontal, insertFirst: true))
        #expect(workspace.bonsplitController.treeSnapshot() == treeBefore)
        #expect(workspace.paneId(forPanelId: moved.id) == pane)
    }

    /// Turn 52 review: a pane's only tab frees its pane, so two columns in
    /// 400 pt swap through an edge drop instead of needing room for three.
    @Test func twoColumnsInFourHundredPointsSwapThroughAnEdgeDrop() throws {
        let workspace = workspace(width: 400)
        defer { workspace.teardownAllPanels() }
        let left = try #require(workspace.focusedPanelId)
        let right = try split(workspace, .right)
        let rightTab = try #require(workspace.surfaceIdFromPanelId(right.id))

        #expect(workspace.moveTabToWholeEdge(rightTab, orientation: .horizontal, insertFirst: true))

        #expect(workspace.bonsplitController.allPaneIds.count == 2)
        let rightFrame = try frame(of: right.id, in: workspace)
        let leftFrame = try frame(of: left, in: workspace)
        #expect(rightFrame.x == 0)
        #expect(leftFrame.x > rightFrame.x)
        #expect(abs(rightFrame.width - 200) < 0.5)
        #expect(workspace.panels[right.id] as? TerminalPanel === right)
    }

    @Test func theOnlyTabOfTheOnlyPaneIsNotAnEdgeMove() throws {
        let workspace = workspace()
        defer { workspace.teardownAllPanels() }
        let tab = try #require(workspace.focusedPanelId.flatMap { workspace.surfaceIdFromPanelId($0) })
        #expect(workspace.wholeEdgeMoveVerdict(tab, orientation: .horizontal, insertFirst: false) == .notApplicable)
    }

    @Test func theTabManagerActionReportsARefusal() throws {
        let manager = TabManager()
        let workspace = try #require(manager.selectedWorkspace)
        workspace.bonsplitController.setContainerFrame(CGRect(x: 0, y: 0, width: 300, height: 800))
        // Under Trace a window's first workspace may start empty: the action needs a focused pane.
        if workspace.focusedPanelId == nil { _ = workspace.openTerminalForVmuxTests() }
        let panelsBefore = workspace.panels.count

        guard case .noSpace = manager.createWholeSplitOutcome(direction: .right) else {
            Issue.record("expected the column to be refused in a 300 pt window")
            return
        }
        #expect(workspace.panels.count == panelsBefore)
        #expect(manager.createWholeSplitOutcome(direction: .down).isAccepted)
    }
}
