import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The Terminals | Workflows switch at the top of the sidebar, with a count on the page that needs a person.
struct TracePageSwitcher: View, Equatable {
    let page: TracePage
    /// Workspaces waiting on a person, shown on Terminals while Workflows is open.
    let terminalsBadge: Int
    /// Runs waiting on a person, shown on Workflows while Terminals is open.
    let workflowsBadge: Int
    let select: (TracePage) -> Void

    nonisolated static func == (lhs: TracePageSwitcher, rhs: TracePageSwitcher) -> Bool {
        lhs.page == rhs.page && lhs.terminalsBadge == rhs.terminalsBadge && lhs.workflowsBadge == rhs.workflowsBadge
    }

    var body: some View {
        HStack(spacing: 2) {
            segment(.terminals, title: String(localized: "trace.page.terminals", defaultValue: "Terminals", bundle: .module), badge: terminalsBadge)
            segment(.workflows, title: String(localized: "trace.page.workflows", defaultValue: "Workflows", bundle: .module), badge: workflowsBadge)
        }
        .padding(2)
        .frame(height: TraceMetrics.controlHeight)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.traceControl))
        .padding(.horizontal, TraceMetrics.controlInset)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
    }

    private func segment(_ target: TracePage, title: String, badge: Int) -> some View {
        let isSelected = page == target
        return Button {
            select(target)
        } label: {
            HStack(spacing: 6) {
                Text(title)
                if !isSelected, badge > 0 {
                    Text(badge, format: .number)
                        .cmuxFont(size: 10.5, weight: .semibold)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Capsule().fill(Color.tracePrimaryFill))
                }
            }
            .cmuxFont(size: 12, weight: .medium)
            .foregroundStyle(isSelected ? Color.traceText : Color.traceSecondary)
            .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isSelected ? Color.traceSegment : Color.clear)
                    .shadow(color: .black.opacity(isSelected ? 0.25 : 0), radius: 1, y: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
