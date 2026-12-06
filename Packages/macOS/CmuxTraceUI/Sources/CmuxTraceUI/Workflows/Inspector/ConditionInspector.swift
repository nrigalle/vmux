import CmuxTrace
import SwiftUI

/// A condition: the expression, and where the run continues when it is false.
struct ConditionInspector: View {
    let condition: ConditionBlock
    /// Blocks after the condition, the only valid targets.
    let laterBlocks: [WorkflowBlock]
    let update: (ConditionBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: condition, update: update)
        InspectorField(
            label: String(localized: "trace.inspector.expression", defaultValue: "Expression", bundle: .module),
            hint: String(localized: "trace.inspector.expressionHint", defaultValue: "For example ${vars.status} == \"ok\". The run goes on when it is true.", bundle: .module)
        ) {
            TextField("", text: edit(\.expression))
                .textFieldStyle(.roundedBorder)
                .cmuxFont(size: 12, design: .monospaced)
        }
        InspectorField(label: String(localized: "trace.inspector.skipTo", defaultValue: "When false, skip to", bundle: .module)) {
            InspectorBlockPicker(
                blockID: edit(\.skipToBlockID),
                candidates: laterBlocks,
                noneTitle: String(localized: "trace.inspector.endOfWorkflow", defaultValue: "End of the workflow", bundle: .module)
            )
        }
    }
}
