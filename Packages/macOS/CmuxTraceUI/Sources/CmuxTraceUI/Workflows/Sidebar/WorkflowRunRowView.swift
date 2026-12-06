import CmuxFoundation
import SwiftUI

/// A run under its workflow: its state glyph, then when it started and its state on one line.
struct WorkflowRunRowView: View, Equatable {
    let run: WorkflowRowValue.Run
    let select: () -> Void

    @State private var isHovering = false

    nonisolated static func == (lhs: WorkflowRunRowView, rhs: WorkflowRunRowView) -> Bool {
        lhs.run == rhs.run
    }

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                WorkflowStateGlyph(state: run.state)
                Text(run.line)
                    .cmuxFont(size: 12)
                    .foregroundStyle(run.state == .needsYou ? Color.traceText : Color.traceSecondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 28)
            .padding(.trailing, 8)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                    .fill(run.isSelected ? Color.traceSelection : (isHovering ? Color.traceControl : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, TraceMetrics.rowInset)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(run.isSelected ? .isSelected : [])
    }
}
