import CmuxFoundation
import SwiftUI

/// A workflow: disclosure, symbol, name and how many runs need a person.
struct WorkflowRowView: View, Equatable {
    let value: WorkflowRowValue
    let isExpanded: Bool
    let toggle: () -> Void
    let select: () -> Void

    @State private var isHovering = false

    nonisolated static func == (lhs: WorkflowRowView, rhs: WorkflowRowView) -> Bool {
        lhs.value == rhs.value && lhs.isExpanded == rhs.isExpanded
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .cmuxFont(size: 10, weight: .semibold)
                    .foregroundStyle(Color.traceTertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 12, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded
                ? String(localized: "trace.workflow.hideRuns", defaultValue: "Hide runs", bundle: .module)
                : String(localized: "trace.workflow.showRuns", defaultValue: "Show runs", bundle: .module))
            Button(action: select) {
                HStack(spacing: 8) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceSecondary)
                        .frame(width: 16)
                    Text(value.name)
                        .cmuxFont(size: 13, weight: .semibold)
                        .foregroundStyle(Color.traceText)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if value.attentionCount > 0 {
                        Text(value.attentionCount, format: .number)
                            .cmuxFont(size: 11, weight: .semibold, monospacedDigit: true)
                            .foregroundStyle(Color.black.opacity(0.85))
                            .padding(.horizontal, 6)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Capsule().fill(Color.traceAttention))
                            .accessibilityLabel(String.localizedStringWithFormat(
                                String(localized: "trace.workflow.attentionCount", defaultValue: "%lld runs need you", bundle: .module),
                                Int64(value.attentionCount)
                            ))
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                .fill(value.isSelected ? Color.traceSelection : (isHovering ? Color.traceControl : Color.clear))
        )
        .padding(.horizontal, TraceMetrics.rowInset)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(value.isSelected ? .isSelected : [])
    }
}
