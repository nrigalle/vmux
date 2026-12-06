import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The dashboard's one bounded detail area: Timeline, Tools or Files under a fixed bar with the
/// counts and a search field. Only the chosen pane scrolls.
struct SessionDetailArea: View {
    let detail: SessionDetail
    let loadHistory: (String) async throws -> SessionFileHistory?

    @State private var tab: SessionDetailTab = .timeline
    @State private var search = ""
    @State private var filter = SessionTimelineFilter()

    var body: some View {
        VStack(spacing: 0) {
            bar
            Rectangle().fill(Color.traceSeparator).frame(height: 1)
            Group {
                switch tab {
                case .timeline:
                    SessionTimelineTable(events: detail.events, droppedEvents: detail.droppedEvents, filter: filter, search: search)
                case .tools:
                    SessionToolTable(stats: detail.toolStats, search: search) { tool in
                        filter = SessionTimelineFilter(kind: .all, tool: tool)
                        search = ""
                        tab = .timeline
                    }
                case .files:
                    SessionFilesView(files: detail.filesTouched, memoryFiles: detail.memoryEdits, search: search, loadHistory: loadHistory)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(RoundedRectangle(cornerRadius: SessionDashboardLayout.cardRadius, style: .continuous).fill(Color.traceSurface))
        .clipShape(RoundedRectangle(cornerRadius: SessionDashboardLayout.cardRadius, style: .continuous))
    }

    private var bar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $tab) {
                Text(segment(String(localized: "trace.dashboard.timeline", defaultValue: "Timeline", bundle: .module), detail.events.count)).tag(SessionDetailTab.timeline)
                Text(segment(String(localized: "trace.dashboard.tools", defaultValue: "Tools", bundle: .module), detail.toolStats.count)).tag(SessionDetailTab.tools)
                Text(segment(String(localized: "trace.dashboard.filesTab", defaultValue: "Files", bundle: .module), detail.filesTouched.count + detail.memoryEdits.count)).tag(SessionDetailTab.files)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if tab == .timeline {
                kindMenu
                if let tool = filter.tool {
                    Button {
                        filter.tool = nil
                    } label: {
                        HStack(spacing: 4) {
                            Text(tool)
                            Image(systemName: "xmark")
                                .cmuxFont(size: 9, weight: .semibold)
                        }
                        .cmuxFont(size: 12, weight: .medium)
                        .foregroundStyle(Color.traceText)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Capsule().fill(Color.traceSelection))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "trace.dashboard.clearTool", defaultValue: "Show every tool", bundle: .module))
                }
            }
            Spacer(minLength: 8)
            TraceSearchField(
                text: $search,
                prompt: String(localized: "trace.dashboard.search", defaultValue: "Search", bundle: .module),
                clearHelp: String(localized: "trace.dashboard.clearSearch", defaultValue: "Clear search", bundle: .module)
            )
            .frame(maxWidth: 200)
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
    }

    private var kindMenu: some View {
        TracePopupMenu(
            options: [
                .init(value: SessionTimelineFilter.Kind.all, title: String(localized: "trace.dashboard.filterAllEvents", defaultValue: "All events", bundle: .module)),
                .init(value: .prompts, title: String(localized: "trace.dashboard.filterPrompts", defaultValue: "Prompts", bundle: .module)),
                .init(value: .toolCalls, title: String(localized: "trace.dashboard.filterToolCalls", defaultValue: "Tool calls", bundle: .module)),
                .init(value: .failures, title: String(localized: "trace.dashboard.filterFailures", defaultValue: "Failures", bundle: .module)),
            ],
            selection: $filter.kind,
            accessibilityTitle: String(localized: "trace.dashboard.filter", defaultValue: "Show", bundle: .module)
        )
        .fixedSize()
    }

    private func segment(_ title: String, _ count: Int) -> String {
        "\(title) \(count.formatted(.number))"
    }
}
