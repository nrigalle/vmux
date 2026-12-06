import CmuxTrace
import SwiftUI

/// A worker's task: its prompt, the agent that runs it (or its own model and effort), and whether
/// each loop pass starts it fresh.
struct WorkerInspector: View {
    let worker: WorkerBlock
    let update: (WorkerBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: worker, update: update)
        InspectorField(
            label: String(localized: "trace.inspector.prompt", defaultValue: "Prompt", bundle: .module),
            hint: String(localized: "trace.inspector.promptHint", defaultValue: "The task. The judge checks each turn against it. ${vars.name} inserts a variable.", bundle: .module)
        ) {
            InspectorTextBox(text: edit(\.prompt), height: 140)
        }
        InspectorRunnerFields(agentID: edit(\.agentID), model: edit(\.model), effort: edit(\.effort), stepName: worker.name)
        Toggle(String(localized: "trace.inspector.restartEachIteration", defaultValue: "Start a fresh session on each loop pass", bundle: .module), isOn: edit(\.restartEachIteration))
            .toggleStyle(.checkbox)
            .cmuxFont(size: 12)
    }
}
