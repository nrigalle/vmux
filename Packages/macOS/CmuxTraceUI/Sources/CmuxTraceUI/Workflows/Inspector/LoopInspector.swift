import CmuxTrace
import SwiftUI

/// A loop: the goal that ends it, the block it goes back to, and its limit.
struct LoopInspector: View {
    let loop: LoopBlock
    /// Blocks before the loop, the only valid targets.
    let earlierBlocks: [WorkflowBlock]
    let update: (LoopBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: loop, update: update)
        InspectorField(
            label: String(localized: "trace.inspector.goal", defaultValue: "Goal", bundle: .module),
            hint: String(localized: "trace.inspector.loopGoalHint", defaultValue: "Checked after each pass. The run goes back until it is met.", bundle: .module)
        ) {
            InspectorTextBox(text: edit(\.goal))
        }
        InspectorField(label: String(localized: "trace.inspector.loopBack", defaultValue: "Go back to", bundle: .module)) {
            InspectorBlockPicker(
                blockID: edit(\.loopBackToBlockID),
                candidates: earlierBlocks,
                noneTitle: String(localized: "trace.inspector.chooseBlock", defaultValue: "Choose a block", bundle: .module)
            )
        }
        HStack(alignment: .top, spacing: 12) {
            InspectorField(label: String(localized: "trace.inspector.maxIterations", defaultValue: "At most", bundle: .module)) {
                Stepper(value: edit(\.maxIterations), in: 1...50) {
                    Text(String.localizedStringWithFormat(
                        String(localized: "trace.inspector.times", defaultValue: "%lld times", bundle: .module),
                        Int64(loop.maxIterations)
                    ))
                    .cmuxFont(size: 12, monospacedDigit: true)
                }
            }
            InspectorRunnerFields(
                agentID: edit(\.evaluatorAgentID),
                model: edit(\.evaluatorModel),
                stepName: loop.name,
                label: String(localized: "trace.inspector.evaluatorModel", defaultValue: "Judged by", bundle: .module)
            )
        }
    }
}
