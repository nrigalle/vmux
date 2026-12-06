import CmuxFoundation
import CmuxTrace
import SwiftUI

/// Calls per tool as a table, most used first; choosing a tool shows its calls in the timeline.
struct SessionToolTable: View {
    let stats: [SessionToolStat]
    let search: String
    let showCalls: (String) -> Void

    var body: some View {
        let shown = search.isEmpty ? stats : stats.filter { $0.name.localizedCaseInsensitiveContains(search) }
        let most = max(stats.first?.calls ?? 1, 1)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(String(localized: "trace.dashboard.column.tool", defaultValue: "Tool", bundle: .module))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(String(localized: "trace.dashboard.column.calls", defaultValue: "Calls", bundle: .module))
                    .frame(width: 64, alignment: .trailing)
                Text(String(localized: "trace.dashboard.column.failed", defaultValue: "Failed", bundle: .module))
                    .frame(width: 64, alignment: .trailing)
                Color.clear.frame(width: 160, height: 1)
            }
            .cmuxFont(size: 11, weight: .medium)
            .foregroundStyle(Color.traceTertiary)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.traceSeparator).frame(height: 1) }
            if shown.isEmpty {
                Text(stats.isEmpty
                    ? String(localized: "trace.dashboard.noTools", defaultValue: "No tool calls.", bundle: .module)
                    : String(localized: "trace.dashboard.noToolMatch", defaultValue: "No tools match.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { stat in
                            SessionToolRow(stat: stat, share: CGFloat(stat.calls) / CGFloat(most)) { showCalls(stat.name) }
                        }
                    }
                }
            }
        }
    }
}

/// One tool: name, calls, failures and its share of the most used tool's calls.
private struct SessionToolRow: View {
    let stat: SessionToolStat
    let share: CGFloat
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(stat.name)
                    .cmuxFont(size: 12, weight: .medium)
                    .foregroundStyle(Color.traceText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(stat.calls, format: .number)
                    .cmuxFont(size: 12, monospacedDigit: true)
                    .foregroundStyle(Color.traceSecondary)
                    .frame(width: 64, alignment: .trailing)
                Text(stat.failures, format: .number)
                    .cmuxFont(size: 12, monospacedDigit: true)
                    .foregroundStyle(stat.failures > 0 ? Color.traceError : Color.traceTertiary)
                    .frame(width: 64, alignment: .trailing)
                Capsule()
                    .fill(Color.traceTrack)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.traceAccent.opacity(0.7)).frame(width: max(4, 160 * share))
                    }
                    .frame(width: 160, height: 4)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(isHovering ? Color.traceHover.opacity(0.5) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(String(localized: "trace.dashboard.showToolCalls", defaultValue: "Show these calls in the timeline", bundle: .module))
    }
}
