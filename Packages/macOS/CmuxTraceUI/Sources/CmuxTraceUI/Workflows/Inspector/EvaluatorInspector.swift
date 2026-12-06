import CmuxTrace
import SwiftUI

/// An evaluator: the goal the run must meet to go on, and the model that checks it.
struct EvaluatorInspector: View {
    let evaluator: EvaluatorBlock
    let update: (EvaluatorBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: evaluator, update: update)
        InspectorField(
            label: String(localized: "trace.inspector.goal", defaultValue: "Goal", bundle: .module),
            hint: String(localized: "trace.inspector.evaluatorHint", defaultValue: "The run fails here when the goal is not met.", bundle: .module)
        ) {
            InspectorTextBox(text: edit(\.goal))
        }
        InspectorRunnerFields(
            agentID: edit(\.evaluatorAgentID),
            model: edit(\.evaluatorModel),
            stepName: evaluator.name,
            label: String(localized: "trace.inspector.evaluatorModel", defaultValue: "Judged by", bundle: .module)
        )
    }
}
