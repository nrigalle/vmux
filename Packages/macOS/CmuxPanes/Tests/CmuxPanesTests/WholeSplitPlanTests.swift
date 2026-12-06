import Bonsplit
import Foundation
import Testing
@testable import CmuxPanes

/// "New Column" / "New Row" add a pane beside the whole tree (item 32). These
/// tests plan it on a real Bonsplit tree, apply it with `splitRoot`, and read
/// the resulting shape and sizes back.
@Suite("Whole workspace split plan")
@MainActor
struct WholeSplitPlanTests {
    private static let minimumWidth = 160.0
    private static let minimumHeight = 85.0

    /// A controller with one pane and one tab, laid out in `size`.
    private func controller(width: Double = 1200, height: Double = 800) -> BonsplitController {
        let controller = BonsplitController()
        controller.setContainerFrame(CGRect(x: 0, y: 0, width: width, height: height))
        return controller
    }

    private func plan(
        _ controller: BonsplitController,
        _ direction: SplitDirection,
        minimum: Double? = nil
    ) -> WholeSplitPlan {
        controller.treeSnapshot().wholeSplitPlan(
            orientation: direction.orientation.rawValue,
            insertFirst: direction.insertFirst,
            minimumExtent: minimum ?? (direction.isHorizontal ? Self.minimumWidth : Self.minimumHeight),
            dividerThickness: 1
        )
    }

    /// Plans and applies a whole split, returning the new pane.
    @discardableResult
    private func apply(_ controller: BonsplitController, _ direction: SplitDirection) throws -> PaneID {
        guard case .fits(let position) = plan(controller, direction) else {
            Issue.record("expected the whole split to fit")
            throw CancellationError()
        }
        return try #require(controller.splitRoot(
            orientation: direction.orientation,
            withTab: Tab(title: "new"),
            insertFirst: direction.insertFirst,
            initialDividerPosition: CGFloat(position)
        ))
    }

    private func frame(of pane: PaneID, in controller: BonsplitController) throws -> PixelRect {
        try #require(controller.layoutSnapshot().panes.first { $0.paneId == pane.id.uuidString }).frame
    }

    @Test func aNewColumnBesideTwoRowsSpansTheFullHeight() throws {
        let controller = controller()
        let top = try #require(controller.focusedPaneId)
        let bottom = try #require(controller.splitPane(top, orientation: .vertical, withTab: Tab(title: "b")))

        let column = try apply(controller, .right)

        guard case .split(let root) = controller.treeSnapshot() else {
            Issue.record("expected a split root")
            return
        }
        #expect(root.orientation == "horizontal")
        guard case .split(let rows) = root.first, case .pane(let newPane) = root.second else {
            Issue.record("expected the two rows first and the new pane second")
            return
        }
        #expect(rows.orientation == "vertical")
        #expect(newPane.id == column.id.uuidString)
        let columnFrame = try frame(of: column, in: controller)
        #expect(columnFrame.height == 800)
        #expect(abs(columnFrame.width - 600) < 0.001)
        // The rows keep their own heights and get the other half of the width.
        #expect(abs(try frame(of: top, in: controller).width - 600) < 0.001)
        let topHeight = try frame(of: top, in: controller).height
        #expect(topHeight == (try frame(of: bottom, in: controller).height))
    }

    @Test func aFourthColumnTakesAQuarterAndKeepsTheOthersProportions() throws {
        let controller = controller()
        let a = try #require(controller.focusedPaneId)
        let b = try #require(controller.splitPane(a, orientation: .horizontal, withTab: Tab(title: "b")))
        let c = try #require(controller.splitPane(b, orientation: .horizontal, withTab: Tab(title: "c")))
        // Unequal columns: 50%, 30%, 20%.
        guard case .split(let root) = controller.treeSnapshot(),
              case .split(let inner) = root.second else {
            Issue.record("expected nested columns")
            return
        }
        _ = controller.setDividerPosition(0.5, forSplit: try #require(UUID(uuidString: root.id)))
        _ = controller.setDividerPosition(0.6, forSplit: try #require(UUID(uuidString: inner.id)))
        let before = try [a, b, c].map { try frame(of: $0, in: controller).width }

        let d = try apply(controller, .right)

        #expect(abs(try frame(of: d, in: controller).width - 300) < 0.001)
        let after = try [a, b, c].map { try frame(of: $0, in: controller).width }
        for (old, new) in zip(before, after) {
            #expect(abs(new - old * 0.75) < 0.001, "width \(old) became \(new)")
        }
    }

    @Test func aNewRowUnderColumnsWithRowsSpansTheFullWidth() throws {
        let controller = controller()
        let left = try #require(controller.focusedPaneId)
        let right = try #require(controller.splitPane(left, orientation: .horizontal, withTab: Tab(title: "r")))
        _ = try #require(controller.splitPane(left, orientation: .vertical, withTab: Tab(title: "l2")))

        let row = try apply(controller, .down)

        let rowFrame = try frame(of: row, in: controller)
        #expect(rowFrame.width == 1200)
        #expect(abs(rowFrame.height - 400) < 0.001)
        #expect(abs(rowFrame.y - 400) < 0.001)
        #expect(abs(try frame(of: right, in: controller).height - 400) < 0.001)
    }

    @Test func aColumnOnTheLeftAndARowOnTopGoFirst() throws {
        let controller = controller()
        let first = try #require(controller.focusedPaneId)
        _ = try #require(controller.splitPane(first, orientation: .horizontal, withTab: Tab(title: "b")))

        let left = try apply(controller, .left)
        let leftFrame = try frame(of: left, in: controller)
        #expect(leftFrame.x == 0)
        #expect(abs(leftFrame.width - 400) < 0.001)
        #expect(leftFrame.height == 800)

        let top = try apply(controller, .up)
        let topFrame = try frame(of: top, in: controller)
        #expect(topFrame.y == 0)
        #expect(topFrame.width == 1200)
        #expect(abs(topFrame.height - 400) < 0.001)
        guard case .split(let root) = controller.treeSnapshot(), case .pane(let firstChild) = root.first else {
            Issue.record("expected the new row as the root's first child")
            return
        }
        #expect(firstChild.id == top.id.uuidString)
    }

    @Test func theRootRunCountsOnlySameOrientationSplitsFromTheRoot() {
        func pane(_ id: String) -> ExternalTreeNode {
            .pane(ExternalPaneNode(id: id, frame: PixelRect(x: 0, y: 0, width: 0, height: 0), tabs: [], selectedTabId: nil))
        }
        func split(_ orientation: String, _ first: ExternalTreeNode, _ second: ExternalTreeNode) -> ExternalTreeNode {
            .split(ExternalSplitNode(id: UUID().uuidString, orientation: orientation, dividerPosition: 0.5, first: first, second: second))
        }
        let tree = split("horizontal", split("vertical", pane("a"), pane("b")), split("horizontal", pane("c"), split("vertical", pane("d"), pane("e"))))
        #expect(tree.rootRunSlotCount(orientation: "horizontal") == 3)
        #expect(tree.rootRunSlotCount(orientation: "vertical") == 1)
        #expect(pane("a").rootRunSlotCount(orientation: "horizontal") == 1)
    }

    @Test func aColumnWithoutRoomIsRefused() throws {
        let controller = controller(width: 400)
        let first = try #require(controller.focusedPaneId)
        _ = try #require(controller.splitPane(first, orientation: .horizontal, withTab: Tab(title: "b")))
        #expect(plan(controller, .right) == .noSpace)
        #expect(plan(controller, .left) == .noSpace)
        // The same window still has room for a row.
        #expect(plan(controller, .down) != .noSpace)
    }

    @Test func aNewColumnShrinksBelowItsTargetSoANarrowColumnKeepsItsMinimum() throws {
        // Columns of 200 and 800 pt: a third (333 pt) for the new column would
        // leave the narrow one 133 pt. The new column takes what is left after
        // every existing column keeps its 160 pt minimum.
        let controller = controller(width: 1001)
        let a = try #require(controller.focusedPaneId)
        _ = try #require(controller.splitPane(a, orientation: .horizontal, withTab: Tab(title: "b")))
        guard case .split(let root) = controller.treeSnapshot() else {
            Issue.record("expected two columns")
            return
        }
        _ = controller.setDividerPosition(0.2, forSplit: try #require(UUID(uuidString: root.id)))

        guard case .fits(let position) = plan(controller, .right) else {
            Issue.record("expected the column to fit")
            return
        }
        // The existing pair needs 160 / 0.2 + 1 = 801 of the 1000 pt.
        #expect(abs((1 - position) * 1000 - 199) < 0.0001)
        let column = try apply(controller, .right)
        #expect(try frame(of: a, in: controller).width >= 160)
        #expect(try frame(of: column, in: controller).width >= 160)
        // At a 400 pt minimum nothing fits beside the three columns.
        #expect(controller.treeSnapshot().wholeSplitPlan(
            orientation: "horizontal",
            insertFirst: false,
            minimumExtent: 400,
            dividerThickness: 1
        ) == .noSpace)
    }

    @Test func theRatioLimitBoundsAnEleventhColumn() throws {
        let controller = controller(width: 4000)
        var last = try #require(controller.focusedPaneId)
        for index in 0..<9 {
            last = try #require(controller.splitPane(last, orientation: .horizontal, withTab: Tab(title: "\(index)")))
        }
        // Ten columns: a new one would get 1/11, below Bonsplit's 0.1 limit.
        guard case .fits(let position) = plan(controller, .right, minimum: 1) else {
            Issue.record("expected the column to fit")
            return
        }
        #expect(abs(position - 0.9) < 0.0001)
    }

    @Test func anUnmeasuredLayoutIsNotRefused() {
        let controller = BonsplitController()
        #expect(plan(controller, .right) == .fits(dividerPosition: 0.5))
    }

    @Test func wholeSplitsSurviveASessionSnapshotAndRestore() throws {
        let controller = controller()
        let top = try #require(controller.focusedPaneId)
        _ = try #require(controller.splitPane(top, orientation: .vertical, withTab: Tab(title: "b")))
        try apply(controller, .right)
        try apply(controller, .right)
        var panelForTab: [TabID: UUID] = [:]
        for pane in controller.allPaneIds {
            for tab in controller.tabs(inPane: pane) { panelForTab[tab.id] = UUID() }
        }
        let codec = SessionSplitContainerLayoutCodec(controller: controller)
        let saved = codec.snapshot { panelForTab[$0] }

        let restored = BonsplitController()
        let welcome = restored.allPaneIds.flatMap { restored.tabs(inPane: $0).map(\.id) }
        var tabForPanel: [UUID: TabID] = [:]
        for panel in panelForTab.values {
            tabForPanel[panel] = try #require(restored.createTab(title: panel.uuidString))
        }
        for tab in welcome { _ = restored.closeTab(tab) }
        let restoredCodec = SessionSplitContainerLayoutCodec(controller: restored)
        #expect(restoredCodec.restoreExistingLayout(saved, panelIDMap: [:], tabIDForPanelID: { tabForPanel[$0] }))
        let panelForRestoredTab = Dictionary(uniqueKeysWithValues: tabForPanel.map { ($0.value, $0.key) })
        #expect(restoredCodec.snapshot { panelForRestoredTab[$0] } == saved)
    }
}

/// Turn 52 review: a tab that leaves its pane empty frees that pane's room.
@Suite("Whole split plan without the emptied pane")
struct WholeSplitPlanRemovingPaneTests {
    private func pane(_ id: String, x: Double, width: Double) -> ExternalTreeNode {
        .pane(ExternalPaneNode(id: id, frame: PixelRect(x: x, y: 0, width: width, height: 800), tabs: [], selectedTabId: nil))
    }

    /// Two columns in 401 pt: `a` (0...200) and `b` (200...401).
    private var twoColumns: ExternalTreeNode {
        .split(ExternalSplitNode(
            id: UUID().uuidString, orientation: "horizontal", dividerPosition: 0.5,
            first: pane("a", x: 0, width: 200.5), second: pane("b", x: 200.5, width: 200.5)
        ))
    }

    private func plan(_ tree: ExternalTreeNode, insertFirst: Bool, removing: String?) -> WholeSplitPlan {
        tree.wholeSplitPlan(
            orientation: "horizontal",
            insertFirst: insertFirst,
            minimumExtent: 160,
            dividerThickness: 1,
            removingPaneId: removing
        )
    }

    @Test func twoColumnsInFourHundredPointsCanSwapThroughAnEdgeDrop() {
        // A third column does not fit beside both...
        #expect(plan(twoColumns, insertFirst: true, removing: nil) == .noSpace)
        // ...but moving b's only tab leaves just a, so b fits on the left, half each.
        #expect(plan(twoColumns, insertFirst: true, removing: "b") == .fits(dividerPosition: 0.5))
        #expect(plan(twoColumns, insertFirst: false, removing: "a") == .fits(dividerPosition: 0.5))
    }

    @Test func theWorkspaceKeepsItsFullExtentWhenAnEdgePaneIsRemoved() {
        // Removing b, the right column, must not shrink the measured width to a's 200 pt.
        guard case .fits(let position) = tree3.wholeSplitPlan(
            orientation: "horizontal", insertFirst: false, minimumExtent: 160,
            dividerThickness: 1, removingPaneId: "c"
        ) else {
            Issue.record("expected the column to fit in the full 601 pt")
            return
        }
        // Two columns left (a, b): the new one targets a third of the full width.
        #expect(abs(position - 2.0 / 3.0) < 0.0001)
    }

    private var tree3: ExternalTreeNode {
        .split(ExternalSplitNode(
            id: UUID().uuidString, orientation: "horizontal", dividerPosition: 2.0 / 3.0,
            first: .split(ExternalSplitNode(
                id: UUID().uuidString, orientation: "horizontal", dividerPosition: 0.5,
                first: pane("a", x: 0, width: 200), second: pane("b", x: 200, width: 200)
            )),
            second: pane("c", x: 400, width: 201)
        ))
    }
}
