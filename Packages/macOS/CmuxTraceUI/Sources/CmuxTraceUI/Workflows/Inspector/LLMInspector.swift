import CmuxTrace
import SwiftUI

/// A single agent turn: its prompt, who answers it, and the variable that keeps the answer.
struct LLMInspector: View {
    let llm: LLMBlock
    let update: (LLMBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: llm, update: update)
        InspectorField(label: String(localized: "trace.inspector.prompt", defaultValue: "Prompt", bundle: .module)) {
            InspectorTextBox(text: edit(\.prompt), height: 140)
        }
        InspectorRunnerFields(agentID: edit(\.agentID), model: edit(\.model), effort: edit(\.effort), stepName: llm.name)
        InspectorField(label: String(localized: "trace.inspector.outputVar", defaultValue: "Keep the result as", bundle: .module)) {
            InspectorVariableField(name: edit(\.outputVar))
        }
    }
}
