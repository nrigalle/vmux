import SwiftUI

/// The canvas background: a quiet grid of dots that moves and scales with the flow, so panning
/// feels like moving over an endless surface.
struct WorkflowCanvasGrid: View {
    /// Where the flow's origin sits in the view.
    var offset: CGPoint = .zero
    var scale: CGFloat = 1

    var body: some View {
        Canvas { context, size in
            // Dots never get closer than 8 points, whatever the zoom.
            var spacing = WorkflowCanvasMetrics.gridSpacing * scale
            while spacing < 8 { spacing *= 2 }
            let dot = Path(ellipseIn: CGRect(x: -0.75, y: -0.75, width: 1.5, height: 1.5))
            let startX = offset.x.truncatingRemainder(dividingBy: spacing) - spacing
            let startY = offset.y.truncatingRemainder(dividingBy: spacing) - spacing
            var y = startY
            while y < size.height {
                var x = startX
                while x < size.width {
                    context.fill(dot.offsetBy(dx: x, dy: y), with: .color(.traceSeparator))
                    x += spacing
                }
                y += spacing
            }
        }
        .background(Color.traceCanvas)
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }
}
