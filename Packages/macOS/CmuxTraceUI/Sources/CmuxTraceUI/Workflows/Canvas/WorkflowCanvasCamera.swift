import CoreGraphics

/// Where the canvas looks: a scale and a translation of the flow, in points.
///
/// The flow is drawn at `offset` (its top-left corner in the viewport) at `scale`. Zooming keeps the
/// point under the pointer still; panning leaves half a viewport of empty margin around the flow,
/// so it can be moved freely without ever getting lost.
struct WorkflowCanvasCamera: Equatable {
    /// Zoom limits.
    static let scaleRange: ClosedRange<CGFloat> = 0.1...2
    /// Margin kept around the flow when fitting it, in points.
    static let fitMargin: CGFloat = 48
    /// Smallest scale a workflow opens at; a flow that would need less opens at it instead.
    static let openingScale: CGFloat = 0.75
    /// Keyboard zoom step.
    static let zoomStep: CGFloat = 1.2

    var scale: CGFloat = 1
    var offset: CGPoint = .zero

    /// The camera after zooming by `factor` around `anchor`, a point of the viewport.
    func zoomed(by factor: CGFloat, around anchor: CGPoint) -> WorkflowCanvasCamera {
        let newScale = min(max(scale * factor, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
        let ratio = newScale / scale
        return WorkflowCanvasCamera(
            scale: newScale,
            offset: CGPoint(x: anchor.x - (anchor.x - offset.x) * ratio, y: anchor.y - (anchor.y - offset.y) * ratio)
        )
    }

    /// The camera after moving the flow by `delta`.
    func panned(by delta: CGSize) -> WorkflowCanvasCamera {
        WorkflowCanvasCamera(scale: scale, offset: CGPoint(x: offset.x + delta.width, y: offset.y + delta.height))
    }

    /// The camera kept so the flow's edges never pass the viewport's center: half a viewport of
    /// empty margin on every side.
    func clamped(content: CGSize, viewport: CGSize) -> WorkflowCanvasCamera {
        let width = content.width * scale
        let height = content.height * scale
        let x = min(max(offset.x, viewport.width / 2 - width), viewport.width / 2)
        let y = min(max(offset.y, viewport.height / 2 - height), viewport.height / 2)
        return WorkflowCanvasCamera(scale: scale, offset: CGPoint(x: x, y: y))
    }

    /// The camera showing the whole flow: at most actual size, never enlarged, centered across,
    /// from the top margin.
    static func fitting(content: CGSize, viewport: CGSize) -> WorkflowCanvasCamera {
        guard content.width > 0, content.height > 0 else { return WorkflowCanvasCamera() }
        let available = CGSize(width: viewport.width - fitMargin * 2, height: viewport.height - fitMargin * 2)
        let scale = min(max(min(1, available.width / content.width, available.height / content.height), scaleRange.lowerBound), 1)
        return WorkflowCanvasCamera(
            scale: scale,
            offset: CGPoint(x: (viewport.width - content.width * scale) / 2, y: fitMargin)
        )
    }

    /// The camera a workflow opens with: fitted when that stays readable, else ``openingScale``
    /// centered across from the top, where Start is.
    static func opening(content: CGSize, viewport: CGSize) -> WorkflowCanvasCamera {
        let fitted = fitting(content: content, viewport: viewport)
        guard fitted.scale < openingScale else { return fitted }
        return WorkflowCanvasCamera(
            scale: openingScale,
            offset: CGPoint(x: (viewport.width - content.width * openingScale) / 2, y: fitMargin)
        )
    }

    /// The camera at `scale`, zoomed around the viewport's center.
    func scaled(to target: CGFloat, viewport: CGSize) -> WorkflowCanvasCamera {
        zoomed(by: target / scale, around: CGPoint(x: viewport.width / 2, y: viewport.height / 2))
    }
}
