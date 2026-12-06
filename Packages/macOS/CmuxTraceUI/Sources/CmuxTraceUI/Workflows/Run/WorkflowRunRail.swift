import CmuxFoundation
import SwiftUI

/// The 240 pt rail beside a run's terminals: its steps in graph order, a parallel group's workers
/// indented under it. Choosing a step brings its terminal forward when it has one.
struct WorkflowRunRail: View {
    /// Rail width, in points.
    static let width: CGFloat = 240

    let rows: [WorkflowRunRailRow]
    let selected: WorkflowSelection?
    let choose: (WorkflowRunRailRow) -> Void
    let hide: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(String(localized: "trace.run.steps", defaultValue: "Steps", bundle: .module))
                    .cmuxFont(size: 12, weight: .semibold)
                    .foregroundStyle(Color.traceSecondary)
                Spacer(minLength: 0)
                Button(String(localized: "trace.run.hideSteps", defaultValue: "Hide", bundle: .module), action: hide)
                    .buttonStyle(.plain)
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceAccentText)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        WorkflowRunRailRowView(row: row, isSelected: row.target == selected) { choose(row) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
        .frame(width: Self.width)
        .background(Color.traceSurface)
    }
}

/// A rail row: 44 pt for a step (name, then agent and state), 32 pt for a group heading.
private struct WorkflowRunRailRowView: View {
    let row: WorkflowRunRailRow
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                WorkflowStateGlyph(state: row.state)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .cmuxFont(size: 13, weight: .medium)
                        .foregroundStyle(Color.traceText)
                        .lineLimit(1)
                    if !row.isGroup, !row.detail.isEmpty {
                        Text(row.detail)
                            .cmuxFont(size: 11)
                            .foregroundStyle(Color.traceSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8 + CGFloat(row.level) * 16)
            .padding(.trailing, 8)
            .frame(height: row.isGroup ? 32 : 44)
            .background(
                RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                    .fill(isSelected ? Color.traceSelection : (isHovering ? Color.traceHover.opacity(0.6) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
