import CmuxTrace
import SwiftUI

/// A script: its interpreter, code and the variable that keeps its output.
struct ScriptInspector: View {
    let script: ScriptBlock
    let update: (ScriptBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: script, update: update)
        InspectorField(label: String(localized: "trace.inspector.interpreter", defaultValue: "Interpreter", bundle: .module)) {
            Picker("", selection: edit(\.interpreter)) {
                ForEach(ScriptBlock.Interpreter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        InspectorField(
            label: String(localized: "trace.inspector.code", defaultValue: "Code", bundle: .module),
            hint: String(localized: "trace.inspector.codeHint", defaultValue: "Runs in the run's folder. Run variables are in its environment; standard output becomes the result.", bundle: .module)
        ) {
            InspectorTextBox(text: edit(\.code), height: 160, isCode: true)
        }
        InspectorField(label: String(localized: "trace.inspector.outputVar", defaultValue: "Keep the result as", bundle: .module)) {
            InspectorVariableField(name: edit(\.outputVar))
        }
    }
}
