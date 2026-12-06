import CmuxTrace
import Foundation

/// Turns workflows and their runs into the sidebar's rows.
@MainActor
struct WorkflowListPresenter {
    /// Finished runs listed under a workflow, after its active ones.
    static let finishedRunsShown = 3

    let model: TraceWorkflowsModel
    let format: TraceFormat
    let now: Date

    /// The row of a workflow with its active runs and latest finished ones.
    /// - Parameters:
    ///   - workflow: The workflow.
    ///   - selectedWorkflowID: The workflow shown in the main area.
    ///   - selectedRunID: The run shown in the main area, nil for the definition or the run list.
    func row(for workflow: Workflow, selectedWorkflowID: String?, selectedRunID: String?) -> WorkflowRowValue {
        let runs = model.runs(of: workflow.id)
        let active = runs.filter { $0.status == .running || $0.status == .pausedNeedsInput }
        let finished = runs.filter { $0.status != .running && $0.status != .pausedNeedsInput }.prefix(Self.finishedRunsShown)
        let listed = active + finished
        return WorkflowRowValue(
            id: workflow.id,
            name: (model.workflow(workflow.id) ?? workflow).name,
            attentionCount: active.filter(\.needsAttention).count,
            isSelected: workflow.id == selectedWorkflowID && selectedRunID == nil,
            runs: listed.map { run in
                let state = WorkflowGlyphState(run)
                let started = format.runStart(Date(timeIntervalSince1970: run.startedAtMs / 1_000), now: now)
                return WorkflowRowValue.Run(id: run.runID, state: state, line: "\(started) · \(state.word)", isSelected: run.runID == selectedRunID)
            },
            hasMoreRuns: runs.count > listed.count
        )
    }
}
