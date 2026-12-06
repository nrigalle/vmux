import CmuxFoundation
import CmuxTrace
import SwiftUI

/// A worker pool: how many agents work at once, then the fields it shares with map.
struct PoolInspector: View {
    let pool: PoolBlock
    let update: (PoolBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: pool, update: update)
        InspectorField(
            label: String(localized: "trace.inspector.concurrency", defaultValue: "Agents at a time", bundle: .module),
            hint: String(localized: "trace.inspector.concurrencyHint", defaultValue: "Each agent takes the next item until the list is done; each item is judged.", bundle: .module)
        ) {
            Stepper(value: edit(\.concurrency), in: 1...20) {
                Text(pool.concurrency, format: .number).cmuxFont(size: 12, monospacedDigit: true)
            }
        }
        ListStepInspector(
            listVar: edit(\.listVar),
            itemVar: edit(\.itemVar),
            prompt: edit(\.prompt),
            agentID: edit(\.agentID),
            model: edit(\.model),
            effort: edit(\.effort),
            stepName: pool.name,
            outputVar: edit(\.outputVar),
            listHint: String(localized: "trace.inspector.poolListHint", defaultValue: "A variable, a ${...} expression, or a file of the run's folder; one item per line.", bundle: .module)
        )
    }
}
