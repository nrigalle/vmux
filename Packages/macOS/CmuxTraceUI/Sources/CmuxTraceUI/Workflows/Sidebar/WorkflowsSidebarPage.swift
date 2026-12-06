import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The Workflows page of the sidebar: each workflow, and under it its active runs and latest
/// finished ones; a run opens its workspace in the main area.
struct WorkflowsSidebarPage: View {
    let model: TraceSidebarModel
    let workflows: TraceWorkflowsModel

    /// Workflows whose runs are listed; the selected one and those with active runs always are.
    @State private var expanded: Set<String> = []
    @State private var collapsed: Set<String> = []

    private let format = TraceFormat()

    var body: some View {
        TimelineView(.everyMinute) { context in
            let presenter = WorkflowListPresenter(model: workflows, format: format, now: context.date)
            let rows = workflows.workflows.map {
                presenter.row(for: $0, selectedWorkflowID: model.selectedWorkflowID, selectedRunID: model.selectedRunID)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    TraceSectionHeader(
                        title: String(localized: "trace.page.workflows", defaultValue: "Workflows", bundle: .module),
                        count: rows.count,
                        actions: [TraceSectionHeader.Action(
                            systemImage: "plus",
                            help: String(localized: "trace.workflow.new", defaultValue: "New workflow", bundle: .module),
                            perform: create
                        )]
                    )
                    if rows.isEmpty {
                        Text(String(localized: "trace.workflow.none", defaultValue: "No workflows yet.", bundle: .module))
                            .cmuxFont(size: 12)
                            .foregroundStyle(Color.traceTertiary)
                            .padding(.horizontal, TraceMetrics.headerLeading)
                            .padding(.vertical, 6)
                    }
                    ForEach(rows) { row in
                        let isExpanded = isExpanded(row)
                        WorkflowRowView(
                            value: row,
                            isExpanded: isExpanded,
                            toggle: { toggle(row, from: isExpanded) },
                            select: { showDefinition(row.id) }
                        )
                        .equatable()
                        if isExpanded {
                            ForEach(row.runs) { run in
                                WorkflowRunRowView(run: run) { showRun(run.id, of: row.id) }
                                    .equatable()
                            }
                            if row.hasMoreRuns || !row.runs.isEmpty {
                                allRunsLink(row.id)
                            }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }

    private func allRunsLink(_ workflowID: String) -> some View {
        Button {
            model.selectedWorkflowID = workflowID
            model.selectedRunID = nil
            model.workflowMode = .runs
        } label: {
            Text(String(localized: "trace.workflow.allRunsLink", defaultValue: "All runs…", bundle: .module))
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceAccentText)
                .padding(.leading, 28 + TraceMetrics.rowInset)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func isExpanded(_ row: WorkflowRowValue) -> Bool {
        if collapsed.contains(row.id) { return false }
        return expanded.contains(row.id) || row.id == model.selectedWorkflowID || row.runs.contains { $0.state == .running || $0.state == .needsYou }
    }

    private func toggle(_ row: WorkflowRowValue, from isExpanded: Bool) {
        if isExpanded {
            expanded.remove(row.id)
            collapsed.insert(row.id)
        } else {
            collapsed.remove(row.id)
            expanded.insert(row.id)
        }
    }

    private func showDefinition(_ workflowID: String) {
        model.selectedWorkflowID = workflowID
        model.selectedRunID = nil
        model.workflowMode = .definition
    }

    private func showRun(_ runID: String, of workflowID: String) {
        model.selectedWorkflowID = workflowID
        model.selectedRunID = runID
        model.workflowMode = .runs
    }

    private func create() {
        Task {
            guard let id = await workflows.create(named: WorkflowPage.newWorkflowName) else { return }
            model.selectedWorkflowID = id
            model.selectedRunID = nil
            model.workflowMode = .definition
        }
    }
}
