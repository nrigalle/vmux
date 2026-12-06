import CmuxTrace
import SwiftUI

/// Who runs a step: one of the workflow's agents, or the step's own Claude model (and effort) when
/// it names none.
struct InspectorRunnerFields: View {
    @Binding var agentID: String?
    @Binding var model: ModelChoice
    /// The step's own effort, nil for steps that have none.
    var effort: Binding<EffortLevel>?
    let stepName: String
    var label = String(localized: "trace.inspector.agent", defaultValue: "Agent", bundle: .module)

    var body: some View {
        InspectorAgentField(agentID: $agentID, stepName: stepName, label: label)
        if agentID == nil {
            HStack(alignment: .top, spacing: 12) {
                InspectorField(label: String(localized: "trace.newSession.model", defaultValue: "Model", bundle: .module)) {
                    InspectorModelPicker(model: $model)
                }
                if let effort {
                    InspectorField(label: String(localized: "trace.newSession.effort", defaultValue: "Effort", bundle: .module)) {
                        InspectorEffortPicker(effort: effort)
                    }
                }
            }
        }
    }
}
