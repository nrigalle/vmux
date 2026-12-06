import CmuxFoundation
import SwiftUI

/// One canvas node: a round icon, then its name and a kind or state line.
struct WorkflowNodeView: View {
    let systemImage: String
    let title: String
    let subtitle: String
    let state: WorkflowNodeState
    var diameter: CGFloat = WorkflowCanvasMetrics.nodeDiameter
    var isSelected = false
    /// Width of the name and state lines.
    var labelWidth: CGFloat = WorkflowCanvasMetrics.labelWidth
    /// Key under which the circle reports its bounds for the canvas's arrows; nil for none.
    var anchorKey: String?

    var body: some View {
        VStack(spacing: 8) {
            Circle()
                .fill(Color.traceSurface)
                .overlay(
                    Circle().strokeBorder(borderColor, style: StrokeStyle(lineWidth: borderWidth, dash: state == .skipped ? [3, 3] : []))
                )
                .overlay(
                    Image(systemName: systemImage)
                        .cmuxFont(size: diameter * 0.3, weight: .medium)
                        .foregroundStyle(state.tint ?? Color.traceSecondary)
                )
                .overlay(alignment: .topTrailing) {
                    if let badge = state.badge, let tint = state.tint {
                        Image(systemName: badge)
                            .cmuxFont(size: 8, weight: .bold)
                            .foregroundStyle(Color.white)
                            .frame(width: 16, height: 16)
                            .background(Circle().fill(tint))
                            .offset(x: 3, y: -3)
                    }
                }
                .frame(width: diameter, height: diameter)
                .anchorPreference(key: WorkflowNodeAnchors.self, value: .bounds) { bounds in
                    anchorKey.map { [$0: bounds] } ?? [:]
                }
            VStack(spacing: 2) {
                Text(title)
                    .cmuxFont(size: 13, weight: .medium)
                    .foregroundStyle(state == .skipped ? Color.traceTertiary : Color.traceText)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(subtitle)
                    .cmuxFont(size: 11)
                    .foregroundStyle(state.tint ?? Color.traceSecondary)
                    .lineLimit(1)
            }
            .frame(width: labelWidth)
        }
        .contentShape(Rectangle())
    }

    private var borderColor: Color {
        if let tint = state.tint { return tint }
        return isSelected ? Color.traceAccent : Color.traceSeparator
    }

    private var borderWidth: CGFloat {
        state.tint != nil || isSelected ? 1.5 : 1
    }
}
