import AppKit
import Bonsplit
import CmuxPanes

/// Turns a tab dragged onto the workspace's outer 12 pt band into a new
/// full-height column or full-width row (item 32), and shows where it will go.
///
/// Every pane drop target (terminal portals, browser portals, SwiftUI panels)
/// owns one router and asks it first on each drag update: inside the band the
/// router answers, elsewhere the pane's own drop zones do. The band lights up
/// only when the move can happen; an accepted drop is refused later only if the
/// layout changed meanwhile. A band without room is refused: the drop is consumed with the
/// reason on screen and never becomes an ordinary pane split.
@MainActor
final class WholeEdgeDropRouter {
    /// The accepted edge drop the next perform will run.
    struct Target: Equatable {
        let workspaceId: UUID
        let tabId: TabID
        let direction: SplitDirection
    }

    /// The router's answer to one drag update.
    enum Answer: Equatable {
        /// Outside the band, or the band cannot apply: the pane's zones answer.
        case notEdgeDrop
        /// In the band with room: answer `.move`, the preview shows the result.
        case accepted
        /// In the band without room: answer no operation, never a pane split;
        /// the reason is on screen.
        case refused
    }

    private(set) var target: Target?
    /// The side of a band the drag hovers but that has no room.
    private(set) var refusedDirection: SplitDirection?
    private let sourceResolver = PaneTransferSourceResolver()
    private let preview = WholeEdgeDropPreview()

    /// Whether the band owns this drag (accepted or refused), so the pane's
    /// own zones must not take it.
    var ownsDrag: Bool { target != nil || refusedDirection != nil }

    /// Resolves a drag over a pane drop view, and shows the preview or the
    /// reason it is refused.
    ///
    /// - Parameters:
    ///   - sender: The live drag.
    ///   - view: The pane drop view under the pointer.
    ///   - workspaceId: The workspace that owns the pane.
    ///   - paneId: The pane under the pointer.
    ///   - isDockHosted: Dock panes have their own split tree and no band.
    ///   - topInset: Tab bar height covered by `view` at its top, if any.
    func update(
        _ sender: any NSDraggingInfo,
        over view: NSView,
        workspaceId: UUID,
        paneId: PaneID,
        isDockHosted: Bool,
        topInset: CGFloat = 0
    ) -> Answer {
        switch resolve(
            sender,
            over: view,
            workspaceId: workspaceId,
            paneId: paneId,
            isDockHosted: isDockHosted,
            topInset: topInset
        ) {
        case .none:
            clear()
            return .notEdgeDrop
        case .refused(let direction):
            target = nil
            preview.hide()
            // Say it once per side, not on every pointer move.
            if refusedDirection != direction {
                WholeSplitRefusalNotice.present(
                    Workspace.wholeSplitNoRoomMessage(orientation: direction.orientation),
                    in: view.window
                )
            }
            refusedDirection = direction
            return .refused
        case .accepted(let resolved):
            refusedDirection = nil
            target = resolved.target
            preview.show(frameInWindow: resolved.previewFrameInWindow, direction: resolved.target.direction, in: view.window)
            return .accepted
        }
    }

    /// Moves the dragged tab into its new column or row. A refused band
    /// consumes the drop: nothing moves and nothing falls through to a split.
    /// - Returns: Whether the tab moved.
    func perform(pasteboard: NSPasteboard, window: NSWindow?) -> Bool {
        defer { clear() }
        guard let target else {
            if refusedDirection != nil { NSSound.beep() }
            return false
        }
        guard let workspace = Workspace.liveWorkspace(id: target.workspaceId),
              let transfer = sourceResolver.transfer(from: pasteboard),
              TabID(uuid: transfer.tabId) == target.tabId,
              let source = sourceResolver.source(for: transfer) else { return false }
        let moved = workspace.moveTabToWholeEdge(
            target.tabId,
            orientation: target.direction.orientation,
            insertFirst: target.direction.insertFirst
        )
        if moved {
            sourceResolver.finishAcceptedDrop(source, id: transfer.tabId, pasteboard: pasteboard)
        } else {
            // The layout changed since the band lit up: say why, move nothing.
            NSSound.beep()
            WholeSplitRefusalNotice.present(
                Workspace.wholeSplitNoRoomMessage(orientation: target.direction.orientation),
                in: window
            )
        }
        return moved
    }

    /// Forgets the drag and hides the preview.
    func clear() {
        target = nil
        refusedDirection = nil
        preview.hide()
    }

    private struct Resolution {
        let target: Target
        let previewFrameInWindow: CGRect
    }

    private enum Outcome {
        case refused(SplitDirection)
        case accepted(Resolution)
    }

    private func resolve(
        _ sender: any NSDraggingInfo,
        over view: NSView,
        workspaceId: UUID,
        paneId: PaneID,
        isDockHosted: Bool,
        topInset: CGFloat
    ) -> Outcome? {
        let pasteboard = sender.draggingPasteboard
        guard !isDockHosted,
              DragOverlayRoutingPolicy.hasBonsplitTabTransfer(pasteboard.types),
              let transfer = sourceResolver.transfer(from: pasteboard),
              transfer.rightSidebarToolMode == nil,
              let workspace = Workspace.liveWorkspace(id: workspaceId) else { return nil }
        let controller = workspace.bonsplitController
        // While a pane is zoomed it is the whole visible workspace: the band
        // and the preview follow what is on screen; sizing still uses the
        // full tree (the move leaves zoom).
        let zoomedPaneId = controller.zoomedPaneId?.id.uuidString
        let paneKey = paneId.id.uuidString
        let tabId = TabID(uuid: transfer.tabId)
        let decision = WholeEdgeDropBand.decision(
            at: view.convert(sender.draggingLocation, from: nil),
            in: view.bounds.size,
            touching: WholeEdgeDropBand.outerEdges(
                ofPane: paneKey,
                in: controller.treeSnapshot(),
                zoomedPaneId: zoomedPaneId
            ),
            topInset: topInset,
            verdict: { direction in
                workspace.wholeEdgeMoveVerdict(
                    tabId,
                    orientation: direction.orientation,
                    insertFirst: direction.insertFirst
                )
            }
        )
        let direction: SplitDirection
        let position: Double
        switch decision {
        case .outsideBand:
            return nil
        case .refused(let side):
            return .refused(side)
        case .accepted(let side, let dividerPosition):
            direction = side
            position = dividerPosition
        }

        let layout = controller.layoutSnapshot()
        guard let paneFrame = layout.panes.first(where: { $0.paneId == paneKey })?.frame else {
            return nil
        }
        let container = WholeEdgeDropBand.containerFrameInWindow(
            viewFrameInWindow: view.convert(view.bounds, to: nil),
            paneFrame: paneFrame,
            containerFrame: layout.containerFrame,
            paneIsZoomed: zoomedPaneId == paneKey
        )
        let previewFrame = WholeEdgeDropBand.previewFrame(
            in: container,
            direction: direction,
            dividerPosition: position,
            dividerThickness: controller.configuration.appearance.dividerThickness
        )
        return .accepted(Resolution(
            target: Target(workspaceId: workspaceId, tabId: tabId, direction: direction),
            previewFrameInWindow: previewFrame
        ))
    }
}

/// The full-span preview of an edge drop: the new column or row's future
/// frame, drawn above the terminal and browser portals with the same style as
/// a pane drop zone. It never takes the mouse, so the drag keeps its target.
@MainActor
final class WholeEdgeDropPreview {
    /// Inset from the planned frame, in points, like a pane zone's padding.
    private static let inset: CGFloat = 4

    private let overlayView = PassThroughOverlayView(frame: .zero)
    private lazy var animator = PaneDropZoneOverlayAnimator(overlayView: overlayView)

    /// Shows the preview at `frameInWindow` (window coordinates, y up).
    func show(frameInWindow: CGRect, direction: SplitDirection, in window: NSWindow?) {
        guard let host = window?.contentView?.superview else {
            hide()
            return
        }
        let frame = host.convert(frameInWindow, from: nil).insetBy(dx: Self.inset, dy: Self.inset)
        animator.setZone(
            Self.zone(for: direction),
            frameForZone: { _ in frame },
            ensureAttached: { [overlayView] in
                if overlayView.superview !== host {
                    overlayView.removeFromSuperview()
                    host.addSubview(overlayView, positioned: .above, relativeTo: nil)
                }
            },
            bringToFront: { [overlayView] in
                guard overlayView.superview === host, host.subviews.last !== overlayView else { return }
                host.addSubview(overlayView, positioned: .above, relativeTo: nil)
            }
        )
    }

    /// Fades the preview out.
    func hide() {
        animator.setZone(nil, frameForZone: { _ in .zero }, ensureAttached: {}, bringToFront: {})
    }

    private static func zone(for direction: SplitDirection) -> DropZone {
        switch direction {
        case .left: return .left
        case .right: return .right
        case .up: return .top
        case .down: return .bottom
        }
    }

    /// An overlay that is drawn but never hit by the mouse or a drag.
    private final class PassThroughOverlayView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
