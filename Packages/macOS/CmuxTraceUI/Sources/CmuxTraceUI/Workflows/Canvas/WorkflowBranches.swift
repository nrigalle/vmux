import SwiftUI

/// The lines between a parallel split and its workers, or between the workers and the merger.
struct WorkflowBranches: View {
    /// Which side of the workers the lines are on.
    enum Side {
        /// From the split down to each worker.
        case fanOut
        /// From each worker down to the merger.
        case fanIn
    }

    let columns: Int
    let side: Side

    var body: some View {
        let width = CGFloat(columns) * WorkflowCanvasMetrics.workerColumnWidth
        Canvas { context, size in
            let column = WorkflowCanvasMetrics.workerColumnWidth
            let middle = size.height / 2
            let centers = (0..<columns).map { CGFloat($0) * column + column / 2 }
            var path = Path()
            let trunkY = side == .fanOut ? (0, middle) : (middle, size.height)
            path.move(to: CGPoint(x: size.width / 2, y: trunkY.0))
            path.addLine(to: CGPoint(x: size.width / 2, y: trunkY.1))
            if let first = centers.first, let last = centers.last, columns > 1 {
                path.move(to: CGPoint(x: first, y: middle))
                path.addLine(to: CGPoint(x: last, y: middle))
            }
            let branchY = side == .fanOut ? (middle, size.height) : (0, middle)
            for center in centers {
                path.move(to: CGPoint(x: center, y: branchY.0))
                path.addLine(to: CGPoint(x: center, y: branchY.1))
            }
            context.stroke(path, with: .color(.traceSeparator), lineWidth: 1)
        }
        .frame(width: width, height: WorkflowCanvasMetrics.branchHeight)
        .accessibilityHidden(true)
    }
}
