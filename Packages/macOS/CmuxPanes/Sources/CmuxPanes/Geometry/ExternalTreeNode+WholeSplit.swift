public import Bonsplit
import Foundation

/// Where a whole-workspace split ("New Column" / "New Row") puts its divider,
/// or that it has no room.
public enum WholeSplitPlan: Sendable, Equatable {
    /// The split fits. Pass `dividerPosition` to `BonsplitController.splitRoot`:
    /// it is the root's first-child share, so the new pane's share is
    /// `dividerPosition` when it goes first (left/up) and `1 - dividerPosition`
    /// otherwise.
    case fits(dividerPosition: Double)
    /// No divider position keeps the new pane and every existing pane at the
    /// minimum: refuse and change nothing.
    case noSpace
}

extension ExternalTreeNode {
    /// How many columns (`"horizontal"`) or rows (`"vertical"`) the root holds:
    /// the slots of the run of same-orientation splits that starts at the root.
    /// A root split the other way, or a single pane, is one slot.
    public func rootRunSlotCount(orientation: String) -> Int {
        guard case .split(let split) = self, split.orientation == orientation else { return 1 }
        return split.first.rootRunSlotCount(orientation: orientation)
            + split.second.rootRunSlotCount(orientation: orientation)
    }

    /// Plans a new pane beside this whole tree, spanning its full height
    /// (horizontal) or full width (vertical).
    ///
    /// With `k` slots in the root run, the new pane targets `1/(k+1)` of the
    /// extent along the axis. The existing tree keeps its own divider positions,
    /// so its panes shrink in proportion and no leaf is equalized. The target
    /// then moves only as far as needed to keep the new pane and every existing
    /// pane at `minimumExtent`, and to keep the root divider inside
    /// `dividerPositionRange`. When no position satisfies both, the plan is
    /// `.noSpace`.
    ///
    /// Frames of zero extent mean the layout has not been measured yet: the
    /// target is returned rather than refusing on unknown geometry.
    ///
    /// `removingPaneId` names a pane the move will empty (its only tab is the
    /// one moving): the plan counts the tree without it, so its room is free,
    /// but keeps the whole workspace's extent.
    ///
    /// - Parameters:
    ///   - orientation: `"horizontal"` for a column, `"vertical"` for a row.
    ///   - insertFirst: Whether the new pane goes left (column) or on top (row).
    ///   - minimumExtent: The smallest width or height a pane may have, in points.
    ///   - dividerThickness: The space one divider takes along the axis, in points.
    ///   - dividerPositionRange: Bonsplit's allowed divider positions.
    ///   - removingPaneId: A pane that will be gone once the move is done.
    public func wholeSplitPlan(
        orientation: String,
        insertFirst: Bool,
        minimumExtent: Double,
        dividerThickness: Double,
        dividerPositionRange: ClosedRange<Double> = 0.1...0.9,
        removingPaneId: String? = nil
    ) -> WholeSplitPlan {
        // Measure the whole workspace, then size against what will remain.
        let extent = axisExtent(isHorizontal: orientation == "horizontal")
        let tree = removingPaneId.flatMap { removingPane($0) } ?? self
        return tree.wholeSplitPlan(
            orientation: orientation,
            insertFirst: insertFirst,
            minimumExtent: minimumExtent,
            dividerThickness: dividerThickness,
            dividerPositionRange: dividerPositionRange,
            extent: extent
        )
    }

    /// The tree without `paneId`: its parent split collapses into the sibling,
    /// as bonsplit does when a pane closes. `nil` when nothing would be left.
    func removingPane(_ paneId: String) -> ExternalTreeNode? {
        switch self {
        case .pane(let pane):
            return pane.id == paneId ? nil : self
        case .split(let split):
            guard let first = split.first.removingPane(paneId) else { return split.second }
            guard let second = split.second.removingPane(paneId) else { return split.first }
            return .split(ExternalSplitNode(
                id: split.id,
                orientation: split.orientation,
                dividerPosition: split.dividerPosition,
                imposedFirstExtent: split.imposedFirstExtent,
                first: first,
                second: second
            ))
        }
    }

    private func wholeSplitPlan(
        orientation: String,
        insertFirst: Bool,
        minimumExtent: Double,
        dividerThickness: Double,
        dividerPositionRange: ClosedRange<Double>,
        extent: Double
    ) -> WholeSplitPlan {
        let slots = rootRunSlotCount(orientation: orientation)
        let targetShare = 1 / Double(slots + 1)
        // The new pane's share allowed by the ratio limit, whichever side it is on.
        let rangeShares = insertFirst
            ? dividerPositionRange
            : (1 - dividerPositionRange.upperBound)...(1 - dividerPositionRange.lowerBound)
        let position = { (share: Double) in insertFirst ? share : 1 - share }

        guard extent > 0 else {
            return .fits(dividerPosition: position(min(max(targetShare, rangeShares.lowerBound), rangeShares.upperBound)))
        }
        let available = extent - dividerThickness
        guard available > 0 else { return .noSpace }

        // Every existing pane keeps its minimum only if the existing tree keeps
        // `required` points; the new pane needs `minimumExtent`.
        let required = requiredExtent(
            orientation: orientation,
            minimumExtent: minimumExtent,
            dividerThickness: dividerThickness
        )
        let lowest = max(minimumExtent / available, rangeShares.lowerBound)
        let highest = min(1 - required / available, rangeShares.upperBound)
        guard lowest <= highest else { return .noSpace }
        return .fits(dividerPosition: position(min(max(targetShare, lowest), highest)))
    }
}
