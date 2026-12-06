import Bonsplit
import CoreGraphics
import Foundation
import Testing
@testable import CmuxPanes

/// A tab dragged onto the workspace's outer 12 pt band becomes a new column or
/// row (item 32). These tests cover where the band is and where its preview goes.
@Suite("Whole edge drop band")
struct WholeEdgeDropBandTests {
    private func pane(_ id: String, x: Double, y: Double, width: Double, height: Double) -> ExternalTreeNode {
        .pane(ExternalPaneNode(id: id, frame: PixelRect(x: x, y: y, width: width, height: height), tabs: [], selectedTabId: nil))
    }

    private func split(_ orientation: String, _ first: ExternalTreeNode, _ second: ExternalTreeNode) -> ExternalTreeNode {
        .split(ExternalSplitNode(id: UUID().uuidString, orientation: orientation, dividerPosition: 0.5, first: first, second: second))
    }

    /// Left column `a`; right column split into `b` (top) and `c` (bottom),
    /// in a container at (100, 50) of 1000 x 800.
    private var tree: ExternalTreeNode {
        split("horizontal",
              pane("a", x: 100, y: 50, width: 500, height: 800),
              split("vertical",
                    pane("b", x: 600, y: 50, width: 500, height: 400),
                    pane("c", x: 600, y: 450, width: 500, height: 400)))
    }

    @Test func eachPaneKnowsWhichOuterEdgesItTouches() {
        #expect(WholeEdgeDropBand.outerEdges(ofPane: "a", in: tree) == [.left, .top, .bottom])
        #expect(WholeEdgeDropBand.outerEdges(ofPane: "b", in: tree) == [.right, .top])
        #expect(WholeEdgeDropBand.outerEdges(ofPane: "c", in: tree) == [.right, .bottom])
        #expect(WholeEdgeDropBand.outerEdges(ofPane: "missing", in: tree) == [])
    }

    @Test func theBandIsTwelvePointsOnTouchedEdgesOnly() {
        let size = CGSize(width: 500, height: 400)
        let edges: WholeEdgeDropBand.Edges = [.right, .bottom]
        // View coordinates have y up: the bottom band is near y = 0.
        #expect(WholeEdgeDropBand.direction(at: CGPoint(x: 495, y: 200), in: size, touching: edges) == .right)
        #expect(WholeEdgeDropBand.direction(at: CGPoint(x: 487, y: 200), in: size, touching: edges) == nil)
        #expect(WholeEdgeDropBand.direction(at: CGPoint(x: 250, y: 5), in: size, touching: edges) == .down)
        #expect(WholeEdgeDropBand.direction(at: CGPoint(x: 5, y: 200), in: size, touching: edges) == nil)
        #expect(WholeEdgeDropBand.direction(at: CGPoint(x: 250, y: 395), in: size, touching: edges) == nil)
        // At a corner the column wins, as in pane drop zones.
        #expect(WholeEdgeDropBand.direction(at: CGPoint(x: 495, y: 5), in: size, touching: edges) == .right)
    }

    @Test func theTopBandStartsBelowTheTabBarAView() {
        let size = CGSize(width: 500, height: 430)
        let edges: WholeEdgeDropBand.Edges = [.top, .left]
        #expect(WholeEdgeDropBand.direction(at: CGPoint(x: 250, y: 425), in: size, touching: edges, topInset: 30) == nil)
        #expect(WholeEdgeDropBand.direction(at: CGPoint(x: 250, y: 395), in: size, touching: edges, topInset: 30) == .up)
        #expect(WholeEdgeDropBand.direction(at: CGPoint(x: 250, y: 380), in: size, touching: edges, topInset: 30) == nil)
    }

    @Test func theContainerIsPlacedFromTheHoveredPane() {
        // Pane c's view sits in the window at (520, 40) (y up), 500 x 370 below
        // a 30 pt tab bar. Its layout frame is (600, 450, 500, 400) in a
        // y-down space whose container is (100, 50, 1000, 800).
        let container = WholeEdgeDropBand.containerFrameInWindow(
            viewFrameInWindow: CGRect(x: 520, y: 40, width: 500, height: 370),
            paneFrame: PixelRect(x: 600, y: 450, width: 500, height: 400),
            containerFrame: PixelRect(x: 100, y: 50, width: 1000, height: 800)
        )
        #expect(container == CGRect(x: 20, y: 40, width: 1000, height: 800))
    }

    @Test func thePreviewIsTheNewPanesFullSpan() {
        let container = CGRect(x: 20, y: 40, width: 1001, height: 801)
        // A third of the width on the right (divider position 2/3).
        let right = WholeEdgeDropBand.previewFrame(in: container, direction: .right, dividerPosition: 2.0 / 3.0, dividerThickness: 1)
        #expect(abs(right.width - 1000.0 / 3) < 0.001)
        #expect(abs(right.maxX - container.maxX) < 0.001)
        #expect(right.minY == container.minY && right.height == container.height)

        let left = WholeEdgeDropBand.previewFrame(in: container, direction: .left, dividerPosition: 0.25, dividerThickness: 1)
        #expect(left.minX == container.minX && abs(left.width - 250) < 0.001)

        // y is up: a row "down" sits at the bottom of the container.
        let down = WholeEdgeDropBand.previewFrame(in: container, direction: .down, dividerPosition: 0.5, dividerThickness: 1)
        #expect(down.minY == container.minY && abs(down.height - 400) < 0.001 && down.width == container.width)
        let up = WholeEdgeDropBand.previewFrame(in: container, direction: .up, dividerPosition: 0.5, dividerThickness: 1)
        #expect(abs(up.maxY - container.maxY) < 0.001 && abs(up.height - 400) < 0.001)
    }
}

/// Turn 52 review: a refused edge drop is told apart from a drag outside the
/// band, and a zoomed pane is the whole visible workspace.
@Suite("Whole edge drop decision")
struct WholeEdgeDropDecisionTests {
    private let size = CGSize(width: 500, height: 400)

    @Test func outsideTheBandThePaneKeepsItsOwnZones() {
        let decision = WholeEdgeDropBand.decision(
            at: CGPoint(x: 250, y: 200), in: size, touching: [.right], verdict: { _ in .fits(dividerPosition: 0.5) }
        )
        #expect(decision == .outsideBand)
    }

    @Test func aBandWithoutRoomIsRefusedNotPassedToThePane() {
        let decision = WholeEdgeDropBand.decision(
            at: CGPoint(x: 495, y: 200), in: size, touching: [.right], verdict: { _ in .noRoom }
        )
        #expect(decision == .refused(.right))
    }

    @Test func aBandThatCannotApplyIsOutsideTheBand() {
        // The only tab of the only pane, or a workspace without a split tree.
        let decision = WholeEdgeDropBand.decision(
            at: CGPoint(x: 495, y: 200), in: size, touching: [.right], verdict: { _ in .notApplicable }
        )
        #expect(decision == .outsideBand)
    }

    @Test func aBandWithRoomIsAccepted() {
        let decision = WholeEdgeDropBand.decision(
            at: CGPoint(x: 250, y: 5), in: size, touching: [.bottom], verdict: { direction in
                direction == .down ? .fits(dividerPosition: 0.5) : .noRoom
            }
        )
        #expect(decision == .accepted(.down, dividerPosition: 0.5))
    }

    @Test func aZoomedPaneTouchesEveryEdgeAndHiddenPanesNone() {
        let tree = ExternalTreeNode.split(ExternalSplitNode(
            id: UUID().uuidString, orientation: "horizontal", dividerPosition: 0.5,
            first: .pane(ExternalPaneNode(id: "a", frame: PixelRect(x: 0, y: 0, width: 300, height: 800), tabs: [], selectedTabId: nil)),
            second: .split(ExternalSplitNode(
                id: UUID().uuidString, orientation: "horizontal", dividerPosition: 0.5,
                first: .pane(ExternalPaneNode(id: "b", frame: PixelRect(x: 300, y: 0, width: 300, height: 800), tabs: [], selectedTabId: nil)),
                second: .pane(ExternalPaneNode(id: "c", frame: PixelRect(x: 600, y: 0, width: 300, height: 800), tabs: [], selectedTabId: nil))
            ))
        ))
        #expect(WholeEdgeDropBand.outerEdges(ofPane: "b", in: tree, zoomedPaneId: "b") == [.left, .right, .top, .bottom])
        #expect(WholeEdgeDropBand.outerEdges(ofPane: "a", in: tree, zoomedPaneId: "b") == [])
        #expect(WholeEdgeDropBand.outerEdges(ofPane: "b", in: tree, zoomedPaneId: nil) == [.top, .bottom])
    }

    @Test func aZoomedPanePlacesThePreviewOnTheVisibleWorkspace() {
        // The zoomed middle column fills the container on screen, whatever its
        // layout frame says.
        let container = WholeEdgeDropBand.containerFrameInWindow(
            viewFrameInWindow: CGRect(x: 20, y: 40, width: 900, height: 770),
            paneFrame: PixelRect(x: 300, y: 0, width: 300, height: 800),
            containerFrame: PixelRect(x: 0, y: 0, width: 900, height: 800),
            paneIsZoomed: true
        )
        #expect(container == CGRect(x: 20, y: 40, width: 900, height: 800))
    }
}
