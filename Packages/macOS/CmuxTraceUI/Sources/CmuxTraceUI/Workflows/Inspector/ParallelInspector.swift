import CmuxFoundation
import CmuxTrace
import SwiftUI

/// A parallel block: its workers, each opened on its own node, and how their results are merged.
struct ParallelInspector: View {
    let parallel: ParallelBlock
    let update: (ParallelBlock) -> Void
    /// Selects a worker's node to edit it.
    let selectWorker: (String) -> Void

    var body: some View {
        let edit = InspectorBinding(block: parallel, update: update)
        InspectorField(label: String(localized: "trace.inspector.workers", defaultValue: "Workers", bundle: .module)) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(parallel.workers, id: \.id) { worker in
                    Button {
                        selectWorker(worker.id)
                    } label: {
                        HStack {
                            Text(worker.name).cmuxFont(size: 12, weight: .medium).foregroundStyle(Color.traceText)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").cmuxFont(size: 10).foregroundStyle(Color.traceTertiary)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius).fill(Color.traceControl))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        InspectorField(
            label: String(localized: "trace.inspector.mergerGoal", defaultValue: "Merger goal", bundle: .module),
            hint: String(localized: "trace.inspector.mergerGoalHint", defaultValue: "One session reads every worker's result and does this.", bundle: .module)
        ) {
            InspectorTextBox(text: edit(\.mergerGoal))
        }
        InspectorRunnerFields(
            agentID: edit(\.mergerAgentID),
            model: edit(\.mergerModel),
            stepName: parallel.name,
            label: String(localized: "trace.inspector.mergerAgent", defaultValue: "Merged by", bundle: .module)
        )
    }
}
