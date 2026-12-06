import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The dashed arrows beside the flow: a loop goes back to its target on the left, a condition
/// skips ahead on the right.
struct WorkflowCanvasArrows: View {
    /// One dashed arrow and its label.
    private struct Arrow: Identifiable {
        let id: String
        let points: [CGPoint]
        /// Where the label sits, beside the arrow's long side.
        let labelCenter: CGPoint
        let label: String
        let isOnLeft: Bool
    }

    let workflow: Workflow
    /// Node circle and group bounds in the canvas's coordinates, by anchor key.
    let frames: [String: CGRect]

    var body: some View {
        let arrows = loopArrows + skipArrows
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for arrow in arrows {
                    var path = Path()
                    path.addLines(arrow.points)
                    context.stroke(path, with: .color(.traceMuted), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    if let tip = arrow.points.last, let before = arrow.points.dropLast().last {
                        context.fill(arrowhead(at: tip, pointingRight: tip.x > before.x), with: .color(.traceMuted))
                    }
                }
            }
            ForEach(arrows) { arrow in
                Text(arrow.label)
                    .cmuxFont(size: 11)
                    .foregroundStyle(Color.traceSecondary)
                    .multilineTextAlignment(arrow.isOnLeft ? .trailing : .leading)
                    .frame(width: 140, alignment: arrow.isOnLeft ? .trailing : .leading)
                    .position(arrow.labelCenter)
            }
        }
        .allowsHitTesting(false)
    }

    private var loopArrows: [Arrow] {
        workflow.blocks.enumerated().compactMap { index, block in
            guard case let .loop(loop) = block,
                  let targetID = loop.loopBackToBlockID,
                  let targetIndex = workflow.index(ofBlock: targetID), targetIndex < index,
                  let from = frames[loop.id], let to = frames[targetID] else { return nil }
            let left = spanFrames(targetIndex...index).map(\.minX).min().map { $0 - WorkflowCanvasMetrics.arrowOffset } ?? from.minX
            let label = String.localizedStringWithFormat(
                String(localized: "trace.workflow.loopArrow", defaultValue: "Back to %1$@, at most %2$lld times", bundle: .module),
                workflow.blocks[targetIndex].name,
                Int64(loop.maxIterations)
            )
            return Arrow(
                id: "loop.\(loop.id)",
                points: [
                    CGPoint(x: from.minX, y: from.midY),
                    CGPoint(x: left, y: from.midY),
                    CGPoint(x: left, y: to.midY),
                    CGPoint(x: to.minX - 2, y: to.midY),
                ],
                labelCenter: CGPoint(x: left - 78, y: (from.midY + to.midY) / 2),
                label: label,
                isOnLeft: true
            )
        }
    }

    private var skipArrows: [Arrow] {
        workflow.blocks.enumerated().compactMap { index, block in
            guard case let .condition(condition) = block, let from = frames[condition.id] else { return nil }
            let targetIndex = condition.skipToBlockID.flatMap(workflow.index(ofBlock:)) ?? workflow.blocks.count
            guard targetIndex > index, let to = frames[condition.skipToBlockID ?? "end"] else { return nil }
            let right = spanFrames(index...(targetIndex - 1)).map(\.maxX).max().map { $0 + WorkflowCanvasMetrics.arrowOffset } ?? from.maxX
            return Arrow(
                id: "skip.\(condition.id)",
                points: [
                    CGPoint(x: from.maxX, y: from.midY),
                    CGPoint(x: right, y: from.midY),
                    CGPoint(x: right, y: to.midY),
                    CGPoint(x: to.maxX + 2, y: to.midY),
                ],
                labelCenter: CGPoint(x: right + 78, y: (from.midY + to.midY) / 2),
                label: String(localized: "trace.workflow.skipArrow", defaultValue: "When false", bundle: .module),
                isOnLeft: false
            )
        }
    }

    /// Frames of the blocks at `indices`, a parallel block by its whole box.
    private func spanFrames(_ indices: ClosedRange<Int>) -> [CGRect] {
        indices.compactMap { index in
            guard workflow.blocks.indices.contains(index) else { return nil }
            let id = workflow.blocks[index].id
            return frames[WorkflowNodeAnchors.groupKey(id)] ?? frames[id]
        }
    }

    private func arrowhead(at tip: CGPoint, pointingRight: Bool) -> Path {
        let back: CGFloat = pointingRight ? -6 : 6
        var path = Path()
        path.move(to: tip)
        path.addLine(to: CGPoint(x: tip.x + back, y: tip.y - 3.5))
        path.addLine(to: CGPoint(x: tip.x + back, y: tip.y + 3.5))
        path.closeSubpath()
        return path
    }
}
