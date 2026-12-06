import CmuxFoundation
import CmuxTrace
import SwiftUI

/// A run on the Workflows page: its toolbar, progress and questions, then its live terminals beside
/// the step rail, its graph, or its activity.
///
/// Live needs the run's workspace to be open; a run whose sessions have all ended shows its graph.
struct WorkflowRunView<Graph: View>: View {
    let model: TraceSidebarModel
    let workflowName: String
    let run: WorkflowRunState
    /// API-equivalent cost of the run's sessions so far, empty when unknown.
    let cost: String
    @Binding var selection: WorkflowSelection?
    let toolbarActions: WorkflowRunToolbar.Actions
    /// Brings a node's session forward in the run's workspace.
    let reveal: (WorkflowSelection) -> Void
    @ViewBuilder let graph: () -> Graph

    var body: some View {
        let hasTerminals = model.liveRunIDs.contains(run.runID)
        let tab = model.runTab == .live && !hasTerminals ? .graph : model.runTab
        let presenter = WorkflowRunPresenter(run: run)
        let attention = presenter.attention
        VStack(spacing: 0) {
            WorkflowRunToolbar(
                workflowName: workflowName,
                run: run,
                tab: Binding { tab } set: { model.runTab = $0 },
                hasTerminals: hasTerminals,
                isRailHidden: !model.isRunRailVisible,
                showRail: { model.isRunRailVisible = true },
                actions: toolbarActions
            )
            WorkflowRunProgressBar(line: presenter.progressLine, state: WorkflowGlyphState(run), cost: cost)
            if !attention.isEmpty {
                WorkflowRunAttentionBar(items: attention) { item in
                    selection = item.target
                    reveal(item.target)
                }
            }
            switch tab {
            case .live:
                HStack(spacing: 0) {
                    if model.isRunRailVisible {
                        WorkflowRunRail(rows: presenter.railRows, selected: selection, choose: { row in
                            selection = row.target
                            reveal(row.target)
                        }, hide: {
                            model.isRunRailVisible = false
                        })
                        Rectangle().fill(Color.traceSeparator).frame(width: 1)
                    }
                    WorkflowTerminalWindow(model: model)
                }
            case .graph:
                graph()
            case .activity:
                WorkflowRunActivity(run: run)
            }
        }
    }
}
