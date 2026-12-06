import CmuxTrace
import SwiftUI

/// A reduce step: the list variable, and whether it is joined or merged by Claude.
struct ReduceInspector: View {
    let reduce: ReduceBlock
    let update: (ReduceBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: reduce, update: update)
        InspectorField(label: String(localized: "trace.inspector.inputVar", defaultValue: "List variable", bundle: .module)) {
            TextField("", text: edit(\.inputVar), prompt: Text(verbatim: "results"))
                .textFieldStyle(.roundedBorder)
                .cmuxFont(size: 12, design: .monospaced)
        }
        InspectorField(label: String(localized: "trace.inspector.reduceMode", defaultValue: "How", bundle: .module)) {
            Picker("", selection: edit(\.mode)) {
                Text(String(localized: "trace.inspector.join", defaultValue: "Join lines", bundle: .module)).tag(ReduceBlock.Mode.concat)
                Text(String(localized: "trace.inspector.mergeWithClaude", defaultValue: "Merge with Claude", bundle: .module)).tag(ReduceBlock.Mode.llm)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        if reduce.mode == .concat {
            InspectorField(label: String(localized: "trace.inspector.separator", defaultValue: "Separator", bundle: .module)) {
                TextField("", text: Binding {
                    reduce.separator.replacingOccurrences(of: "\n", with: "\\n")
                } set: { value in
                    var copy = reduce
                    copy.separator = value.replacingOccurrences(of: "\\n", with: "\n")
                    update(copy)
                })
                .textFieldStyle(.roundedBorder)
                .cmuxFont(size: 12, design: .monospaced)
            }
        } else {
            InspectorField(label: String(localized: "trace.inspector.goal", defaultValue: "Goal", bundle: .module)) {
                InspectorTextBox(text: edit(\.mergerGoal))
            }
            InspectorRunnerFields(agentID: edit(\.mergerAgentID), model: edit(\.mergerModel), stepName: reduce.name)
        }
        InspectorField(label: String(localized: "trace.inspector.outputVar", defaultValue: "Keep the result as", bundle: .module)) {
            InspectorVariableField(name: edit(\.outputVar))
        }
    }
}
