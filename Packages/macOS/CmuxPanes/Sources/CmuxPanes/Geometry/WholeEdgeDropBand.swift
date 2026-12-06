public import Bonsplit
public import CoreGraphics
import Foundation

/// The workspace's outer drop band: a tab dragged within 12 pt of the
/// workspace's outer edge becomes a new full-height column or full-width row
/// (item 32). Pure geometry, shared by every pane drop target and its preview.
public enum WholeEdgeDropBand {
    /// The band's width along each outer edge, in points.
    public static let thickness: CGFloat = 12

    /// The outer workspace edges a pane touches.
    public struct Edges: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let left = Edges(rawValue: 1 << 0)
        public static let right = Edges(rawValue: 1 << 1)
        public static let top = Edges(rawValue: 1 << 2)
        public static let bottom = Edges(rawValue: 1 << 3)
    }

    /// What a drag in a pane's drop view asks of the outer band.
    public enum Decision: Equatable, Sendable {
        /// Not in the band, or the band cannot apply here: the pane's own
        /// drop zones answer.
        case outsideBand
        /// In the band, but the new column or row has no room. The drop is
        /// consumed with the reason; it never becomes a pane split.
        case refused(SplitDirection)
        /// In the band with room: the move's planned divider position.
        case accepted(SplitDirection, dividerPosition: Double)
    }

    /// Whether moving the dragged tab to one side can happen.
    public enum MoveVerdict: Equatable, Sendable {
        case fits(dividerPosition: Double)
        case noRoom
        /// Nothing to do there: the only tab of the only pane, or a workspace
        /// without a local split tree.
        case notApplicable
    }

    /// Decides a drag at `location`: outside the band, refused, or accepted.
    /// `verdict` is asked only for the band's side.
    public static func decision(
        at location: CGPoint,
        in size: CGSize,
        touching edges: Edges,
        topInset: CGFloat = 0,
        verdict: (SplitDirection) -> MoveVerdict
    ) -> Decision {
        guard let direction = direction(at: location, in: size, touching: edges, topInset: topInset) else {
            return .outsideBand
        }
        switch verdict(direction) {
        case .fits(let position): return .accepted(direction, dividerPosition: position)
        case .noRoom: return .refused(direction)
        case .notApplicable: return .outsideBand
        }
    }

    /// The outer edges of the whole tree that `paneId`'s frame reaches, read
    /// from the tree's pane frames (y down). An unknown pane touches nothing.
    /// While a pane is zoomed it is the whole visible workspace: it touches
    /// every edge and the hidden panes touch none.
    public static func outerEdges(ofPane paneId: String, in tree: ExternalTreeNode, zoomedPaneId: String? = nil) -> Edges {
        if let zoomedPaneId {
            return zoomedPaneId == paneId ? [.left, .right, .top, .bottom] : []
        }
        let frames = paneFrames(in: tree)
        guard let pane = frames[paneId],
              let minX = frames.values.map(\.x).min(),
              let minY = frames.values.map(\.y).min(),
              let maxX = frames.values.map({ $0.x + $0.width }).max(),
              let maxY = frames.values.map({ $0.y + $0.height }).max() else { return [] }
        // Frames come from divider fractions: allow half a point of rounding.
        let tolerance = 0.5
        var edges: Edges = []
        if abs(pane.x - minX) <= tolerance { edges.insert(.left) }
        if abs(pane.x + pane.width - maxX) <= tolerance { edges.insert(.right) }
        if abs(pane.y - minY) <= tolerance { edges.insert(.top) }
        if abs(pane.y + pane.height - maxY) <= tolerance { edges.insert(.bottom) }
        return edges
    }

    /// The whole split a drag at `location` asks for, or `nil` outside the band.
    ///
    /// - Parameters:
    ///   - location: The drag point in the pane drop view, y up.
    ///   - size: The pane drop view's size.
    ///   - edges: The outer edges this pane touches; only those carry a band.
    ///   - topInset: Chrome at the top of the view (a tab bar the view covers):
    ///     the top band starts below it, so the tab bar keeps its own drop.
    /// - Returns: The side for the new pane. At a corner the column wins, as
    ///   in the per-pane drop zones.
    public static func direction(
        at location: CGPoint,
        in size: CGSize,
        touching edges: Edges,
        topInset: CGFloat = 0
    ) -> SplitDirection? {
        guard location.x >= 0, location.y >= 0, location.x <= size.width, location.y <= size.height else {
            return nil
        }
        if edges.contains(.left), location.x < thickness { return .left }
        if edges.contains(.right), location.x > size.width - thickness { return .right }
        let contentTop = size.height - max(0, topInset)
        if edges.contains(.top), location.y <= contentTop, location.y > contentTop - thickness { return .up }
        if edges.contains(.bottom), location.y < thickness { return .down }
        return nil
    }

    /// The workspace container in window coordinates (y up), placed from the
    /// hovered pane: its drop view shares the pane's left and bottom edges
    /// (a tab bar only adds height on top), and the layout frames give the
    /// offsets from that pane to the container.
    ///
    /// - Parameters:
    ///   - viewFrameInWindow: The pane drop view's frame in the window, y up.
    ///   - paneFrame: The pane's layout frame, y down.
    ///   - containerFrame: The workspace container's layout frame, same space.
    ///   - paneIsZoomed: The pane fills the container on screen, whatever its
    ///     layout frame says, so the container sits on the view's own corner.
    public static func containerFrameInWindow(
        viewFrameInWindow: CGRect,
        paneFrame: PixelRect,
        containerFrame: PixelRect,
        paneIsZoomed: Bool = false
    ) -> CGRect {
        let paneFrame = paneIsZoomed ? containerFrame : paneFrame
        let paneMaxY = paneFrame.y + paneFrame.height
        let containerMaxY = containerFrame.y + containerFrame.height
        return CGRect(
            x: viewFrameInWindow.minX - CGFloat(paneFrame.x - containerFrame.x),
            y: viewFrameInWindow.minY - CGFloat(containerMaxY - paneMaxY),
            width: CGFloat(containerFrame.width),
            height: CGFloat(containerFrame.height)
        )
    }

    /// Where the new pane will sit inside `container` (y up) after
    /// `splitRoot(…, initialDividerPosition: dividerPosition)`.
    public static func previewFrame(
        in container: CGRect,
        direction: SplitDirection,
        dividerPosition: Double,
        dividerThickness: CGFloat
    ) -> CGRect {
        let share = CGFloat(direction.insertFirst ? dividerPosition : 1 - dividerPosition)
        if direction.isHorizontal {
            let extent = max(0, container.width - dividerThickness) * share
            let x = direction == .left ? container.minX : container.maxX - extent
            return CGRect(x: x, y: container.minY, width: extent, height: container.height)
        }
        let extent = max(0, container.height - dividerThickness) * share
        // y is up: a row on top hugs maxY, a row at the bottom hugs minY.
        let y = direction == .up ? container.maxY - extent : container.minY
        return CGRect(x: container.minX, y: y, width: container.width, height: extent)
    }

    private static func paneFrames(in node: ExternalTreeNode) -> [String: PixelRect] {
        switch node {
        case .pane(let pane):
            return [pane.id: pane.frame]
        case .split(let split):
            return paneFrames(in: split.first).merging(paneFrames(in: split.second)) { first, _ in first }
        }
    }
}
