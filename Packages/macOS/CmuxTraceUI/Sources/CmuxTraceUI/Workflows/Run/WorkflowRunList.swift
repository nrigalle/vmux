import CmuxFoundation
import CmuxTrace
import SwiftUI

/// Every run of a workflow: a title and a summary of all runs, then search, a status filter and the
/// sort, then a table whose columns line up on every row. Opening a run shows its terminals while it
/// runs and its activity once it ended.
struct WorkflowRunList: View {
    /// Status filter choices.
    enum StatusFilter: Hashable, CaseIterable {
        case any, active, needsYou, done, failed, stopped
    }

    /// Sort choices.
    enum Sort: Hashable, CaseIterable {
        case newest, oldest, longest
    }

    /// Column widths, in points.
    private enum Column {
        static let glyph: CGFloat = 20
        static let started: CGFloat = 176
        static let status: CGFloat = 128
        static let duration: CGFloat = 80
        static let cost: CGFloat = 104
        static let folderMinimum: CGFloat = 144
        static let gap: CGFloat = 12
    }

    let runs: [WorkflowRunState]
    /// API-equivalent cost of a run, empty when unknown.
    let cost: (WorkflowRunState) -> String
    let open: (WorkflowRunState) -> Void
    let runWorkflow: () -> Void
    let fixDefinition: () -> Void

    @State private var search = ""
    @State private var statusFilter: StatusFilter = .any
    @State private var sort: Sort = .newest

    private let format = TraceFormat()

    var body: some View {
        let now = Date()
        let shown = filteredRuns(now: now)
        GeometryReader { proxy in
            let width = min(proxy.size.width - 48, 1_200)
            VStack(alignment: .leading, spacing: 0) {
                header(now: now)
                if !runs.isEmpty {
                    controls(width: width)
                        .padding(.top, 16)
                        .padding(.bottom, 12)
                }
                if runs.isEmpty {
                    emptyState(
                        title: String(localized: "trace.run.noRunsTitle", defaultValue: "No runs yet", bundle: .module),
                        message: String(localized: "trace.run.noRunsMessage", defaultValue: "Run this workflow to create its first workspace.", bundle: .module),
                        action: (String(localized: "trace.workflow.run", defaultValue: "Run workflow", bundle: .module), runWorkflow)
                    )
                } else if shown.isEmpty {
                    emptyState(
                        title: String(localized: "trace.run.noMatchTitle", defaultValue: "No matching runs", bundle: .module),
                        message: "",
                        action: (String(localized: "trace.run.clearFilters", defaultValue: "Clear filters", bundle: .module), clearFilters)
                    )
                } else {
                    table(shown, now: now)
                }
            }
            .frame(width: width, alignment: .topLeading)
            .padding(.top, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color.traceCanvas)
    }

    private func header(now: Date) -> some View {
        let active = runs.filter { $0.status == .running || $0.status == .pausedNeedsInput }.count
        let weekAgo = now.addingTimeInterval(-7 * 86_400).timeIntervalSince1970 * 1_000
        let failed = runs.filter { $0.status == .failed && $0.startedAtMs >= weekAgo }.count
        return VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "trace.run.listTitle", defaultValue: "Runs", bundle: .module))
                .cmuxFont(size: 20, weight: .semibold)
                .foregroundStyle(Color.traceText)
            HStack(spacing: 0) {
                Text(String.localizedStringWithFormat(String(localized: "trace.workflow.runCount", defaultValue: "%lld runs", bundle: .module), Int64(runs.count)))
                    .foregroundStyle(Color.traceSecondary)
                if active > 0 {
                    Text(" · ").foregroundStyle(Color.traceSecondary)
                    Text(String.localizedStringWithFormat(String(localized: "trace.workflow.activeCount", defaultValue: "%lld active", bundle: .module), Int64(active)))
                        .foregroundStyle(Color.traceSecondary)
                }
                if failed > 0 {
                    Text(" · ").foregroundStyle(Color.traceSecondary)
                    Text(String.localizedStringWithFormat(String(localized: "trace.run.failedThisWeek", defaultValue: "%lld failed in the last 7 days", bundle: .module), Int64(failed)))
                        .foregroundStyle(Color.traceError)
                }
            }
            .cmuxFont(size: 12)
        }
    }

    private func controls(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            TraceSearchField(
                text: $search,
                prompt: String(localized: "trace.run.searchRuns", defaultValue: "Search runs", bundle: .module),
                clearHelp: String(localized: "trace.dashboard.clearSearch", defaultValue: "Clear search", bundle: .module)
            )
            .frame(minWidth: 240, maxWidth: 480)
            TracePopupMenu(
                options: StatusFilter.allCases.map { .init(value: $0, title: title(of: $0)) },
                selection: $statusFilter,
                accessibilityTitle: String(localized: "trace.run.statusFilter", defaultValue: "Status", bundle: .module)
            )
            .frame(width: 144)
            Spacer(minLength: 8)
            TracePopupMenu(
                options: Sort.allCases.map { .init(value: $0, title: title(of: $0)) },
                selection: $sort,
                accessibilityTitle: String(localized: "trace.run.sort", defaultValue: "Sort", bundle: .module)
            )
            .frame(width: 136)
        }
        .frame(height: 32)
    }

    private func table(_ shown: [WorkflowRunState], now: Date) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(Array(shown.enumerated()), id: \.element.runID) { index, run in
                        WorkflowRunListRow(
                            run: run,
                            started: format.runStart(Date(timeIntervalSince1970: run.startedAtMs / 1_000), now: now),
                            duration: duration(of: run, now: now),
                            cost: cost(run),
                            showsSeparator: index < shown.count - 1
                        ) { open(run) }
                    }
                } header: {
                    columnsHeader
                }
            }
        }
    }

    private var columnsHeader: some View {
        HStack(spacing: Column.gap) {
            Color.clear.frame(width: Column.glyph, height: 1)
            Text(String(localized: "trace.run.column.started", defaultValue: "Started", bundle: .module)).frame(width: Column.started, alignment: .leading)
            Text(String(localized: "trace.run.column.status", defaultValue: "Status", bundle: .module)).frame(width: Column.status, alignment: .leading)
            Text(String(localized: "trace.run.column.duration", defaultValue: "Duration", bundle: .module)).frame(width: Column.duration, alignment: .trailing)
            Text(String(localized: "trace.run.column.cost", defaultValue: "API equivalent", bundle: .module)).frame(width: Column.cost, alignment: .trailing)
            Text(String(localized: "trace.run.column.folder", defaultValue: "Folder", bundle: .module)).frame(minWidth: Column.folderMinimum, maxWidth: .infinity, alignment: .leading)
        }
        .cmuxFont(size: 11, weight: .medium)
        .foregroundStyle(Color.traceTertiary)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Color.traceCanvas)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.traceSeparator).frame(height: 1) }
    }

    private func emptyState(title: String, message: String, action: (String, () -> Void)) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .cmuxFont(size: 15, weight: .semibold)
                .foregroundStyle(Color.traceText)
            if !message.isEmpty {
                Text(message)
                    .cmuxFont(size: 13)
                    .foregroundStyle(Color.traceSecondary)
            }
            Button(action.0, action: action.1)
                .buttonStyle(TraceButtonStyle(kind: runs.isEmpty ? .primary : .secondary))
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func filteredRuns(now: Date) -> [WorkflowRunState] {
        let matching = runs.filter { run in
            guard matches(run, statusFilter) else { return false }
            guard !search.isEmpty else { return true }
            let text = [format.runStart(Date(timeIntervalSince1970: run.startedAtMs / 1_000), now: now), WorkflowGlyphState(run).word, run.cwd ?? ""]
            return text.contains { $0.localizedCaseInsensitiveContains(search) }
        }
        switch sort {
        case .newest: return matching.sorted { $0.startedAtMs > $1.startedAtMs }
        case .oldest: return matching.sorted { $0.startedAtMs < $1.startedAtMs }
        case .longest: return matching.sorted { length($0, now: now) > length($1, now: now) }
        }
    }

    private func matches(_ run: WorkflowRunState, _ filter: StatusFilter) -> Bool {
        switch filter {
        case .any: return true
        case .active: return run.status == .running || run.status == .pausedNeedsInput
        case .needsYou: return run.needsAttention
        case .done: return run.status == .completed
        case .failed: return run.status == .failed
        case .stopped: return run.status == .interrupted
        }
    }

    private func length(_ run: WorkflowRunState, now: Date) -> Double {
        (run.endedAtMs ?? now.timeIntervalSince1970 * 1_000) - run.startedAtMs
    }

    private func duration(of run: WorkflowRunState, now: Date) -> String {
        format.duration(length(run, now: now) / 1_000)
    }

    private func clearFilters() {
        search = ""
        statusFilter = .any
    }

    private func title(of filter: StatusFilter) -> String {
        switch filter {
        case .any: return String(localized: "trace.run.filter.any", defaultValue: "Any status", bundle: .module)
        case .active: return String(localized: "trace.run.filter.active", defaultValue: "Active", bundle: .module)
        case .needsYou: return WorkflowGlyphState.needsYou.word
        case .done: return WorkflowGlyphState.done.word
        case .failed: return WorkflowGlyphState.failed.word
        case .stopped: return WorkflowGlyphState.stopped.word
        }
    }

    private func title(of sort: Sort) -> String {
        switch sort {
        case .newest: return String(localized: "trace.run.sort.newest", defaultValue: "Newest first", bundle: .module)
        case .oldest: return String(localized: "trace.run.sort.oldest", defaultValue: "Oldest first", bundle: .module)
        case .longest: return String(localized: "trace.run.sort.longest", defaultValue: "Longest first", bundle: .module)
        }
    }
}

/// A run of the table: state, start, status, duration, cost and folder on fixed columns.
private struct WorkflowRunListRow: View {
    let run: WorkflowRunState
    let started: String
    let duration: String
    let cost: String
    let showsSeparator: Bool
    let open: () -> Void

    @State private var isHovering = false
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let state = WorkflowGlyphState(run)
        Button(action: open) {
            HStack(spacing: 12) {
                WorkflowStateGlyph(state: state)
                    .frame(width: 20)
                Text(started)
                    .foregroundStyle(Color.traceText)
                    .frame(width: 176, alignment: .leading)
                Text(state.word)
                    .foregroundStyle(state.tint)
                    .frame(width: 128, alignment: .leading)
                Text(duration)
                    .monospacedDigit()
                    .foregroundStyle(Color.traceSecondary)
                    .frame(width: 80, alignment: .trailing)
                Text(cost.isEmpty ? String(localized: "trace.run.costUnknown", defaultValue: "Unknown", bundle: .module) : cost)
                    .monospacedDigit()
                    .foregroundStyle(cost.isEmpty ? Color.traceTertiary : Color.traceSecondary)
                    .frame(width: 104, alignment: .trailing)
                Text(run.cwd.map { ($0 as NSString).lastPathComponent } ?? "")
                    .foregroundStyle(Color.traceSecondary)
                    .lineLimit(1)
                    .frame(minWidth: 144, maxWidth: .infinity, alignment: .leading)
                    .help(run.cwd ?? "")
            }
            .cmuxFont(size: 13)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(isHovering ? Color.traceHover.opacity(0.6) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .overlay(alignment: .bottom) {
            if showsSeparator, !isHovering {
                Rectangle().fill(Color.traceSeparator).frame(height: 1 / max(displayScale, 1)).padding(.horizontal, 10)
            }
        }
    }
}
