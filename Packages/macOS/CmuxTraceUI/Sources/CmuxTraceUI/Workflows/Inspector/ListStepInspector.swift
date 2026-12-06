import CmuxTrace
import SwiftUI

/// The fields map and pool steps share: the list, the item's name, the prompt run for each item,
/// who runs it, and the variable that keeps the outputs.
struct ListStepInspector: View {
    @Binding var listVar: String
    @Binding var itemVar: String
    @Binding var prompt: String
    @Binding var agentID: String?
    @Binding var model: ModelChoice
    @Binding var effort: EffortLevel
    let stepName: String
    @Binding var outputVar: String?
    /// What the list may be, shown under its field.
    let listHint: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            InspectorField(label: String(localized: "trace.inspector.list", defaultValue: "List", bundle: .module), hint: listHint) {
                TextField("", text: $listVar, prompt: Text(verbatim: "leads"))
                    .textFieldStyle(.roundedBorder)
                    .cmuxFont(size: 12, design: .monospaced)
            }
            InspectorField(label: String(localized: "trace.inspector.itemVar", defaultValue: "Each item as", bundle: .module)) {
                TextField("", text: $itemVar, prompt: Text(verbatim: "item"))
                    .textFieldStyle(.roundedBorder)
                    .cmuxFont(size: 12, design: .monospaced)
            }
            .frame(width: 110)
        }
        InspectorField(label: String(localized: "trace.inspector.prompt", defaultValue: "Prompt", bundle: .module)) {
            InspectorTextBox(text: $prompt, height: 120)
        }
        InspectorRunnerFields(agentID: $agentID, model: $model, effort: $effort, stepName: stepName)
        InspectorField(label: String(localized: "trace.inspector.outputVar", defaultValue: "Keep the result as", bundle: .module)) {
            InspectorVariableField(name: $outputVar)
        }
    }
}
