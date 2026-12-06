import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The timeline as a table of 32 pt rows (time, type, details) that expand in place to show the
/// whole line. Rows are built lazily, so five events and five thousand scroll the same.
struct SessionTimelineTable: View {
    let events: [SessionDetailEvent]
    /// Older events the reader left out.
    let droppedEvents: Int
    let filter: SessionTimelineFilter
    let search: String

    /// Width of the time column: a time with seconds and a day period in any locale.
    static let timeWidth: CGFloat = 84

    @State private var expanded: Set<Int> = []

    var body: some View {
        let shown = events.filter { filter.shows($0, search: search) }
        VStack(spacing: 0) {
            header
            if shown.isEmpty {
                Text(String(localized: "trace.dashboard.noEvents", defaultValue: "No events match.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if droppedEvents > 0, filter == SessionTimelineFilter(), search.isEmpty {
                            Text(String.localizedStringWithFormat(
                                String(localized: "trace.dashboard.droppedEvents", defaultValue: "%lld earlier events not shown", bundle: .module),
                                Int64(droppedEvents)
                            ))
                            .cmuxFont(size: 11)
                            .foregroundStyle(Color.traceTertiary)
                            .frame(height: 32)
                            .padding(.horizontal, 12)
                        }
                        ForEach(shown) { event in
                            row(event)
                        }
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(String(localized: "trace.dashboard.column.time", defaultValue: "Time", bundle: .module))
                .frame(width: Self.timeWidth, alignment: .leading)
            Text(String(localized: "trace.dashboard.column.type", defaultValue: "Type", bundle: .module))
                .frame(width: 120, alignment: .leading)
            Text(String(localized: "trace.dashboard.column.details", defaultValue: "Details", bundle: .module))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .cmuxFont(size: 11, weight: .medium)
        .foregroundStyle(Color.traceTertiary)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.traceSeparator).frame(height: 1) }
    }

    private func row(_ event: SessionDetailEvent) -> some View {
        let isExpanded = expanded.contains(event.id)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(event.date.map { $0.formatted(.dateTime.hour().minute().second()) } ?? "")
                .cmuxFont(size: 11, monospacedDigit: true)
                .foregroundStyle(Color.traceTertiary)
                .lineLimit(1)
                .frame(width: Self.timeWidth, alignment: .leading)
            Label {
                Text(type(of: event))
                    .lineLimit(1)
            } icon: {
                Image(systemName: icon(event))
                    .foregroundStyle(event.failed ? Color.traceError : Color.traceTertiary)
            }
            .cmuxFont(size: 12, weight: .medium)
            .foregroundStyle(Color.traceText)
            .frame(width: 120, alignment: .leading)
            Text(event.summary)
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceSecondary)
                .lineLimit(isExpanded ? nil : 1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            if event.failed {
                Text(String(localized: "trace.dashboard.failed", defaultValue: "Failed", bundle: .module))
                    .cmuxFont(size: 11, weight: .medium)
                    .foregroundStyle(Color.traceError)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isExpanded ? 8 : 0)
        .frame(minHeight: 32)
        .contentShape(Rectangle())
        .onTapGesture {
            if isExpanded { expanded.remove(event.id) } else { expanded.insert(event.id) }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isExpanded
            ? String(localized: "trace.dashboard.collapseHint", defaultValue: "Shows one line", bundle: .module)
            : String(localized: "trace.dashboard.expandHint", defaultValue: "Shows the whole line", bundle: .module))
    }

    private func icon(_ event: SessionDetailEvent) -> String {
        switch event.kind {
        case .prompt: return "text.bubble"
        case .compaction: return "arrow.triangle.2.circlepath"
        case .toolCall: return event.failed ? "exclamationmark.circle" : "chevron.right"
        }
    }

    private func type(of event: SessionDetailEvent) -> String {
        switch event.kind {
        case .prompt: return String(localized: "trace.dashboard.prompt", defaultValue: "Prompt", bundle: .module)
        case .compaction: return String(localized: "trace.dashboard.compaction", defaultValue: "Compacted", bundle: .module)
        case .toolCall: return event.tool ?? ""
        }
    }
}
