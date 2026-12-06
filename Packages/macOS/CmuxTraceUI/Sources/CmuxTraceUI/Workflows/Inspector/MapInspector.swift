import CmuxTrace
import SwiftUI

/// A map step: one Claude turn per item of a list variable.
struct MapInspector: View {
    let map: MapBlock
    let update: (MapBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: map, update: update)
        ListStepInspector(
            listVar: edit(\.listVar),
            itemVar: edit(\.itemVar),
            prompt: edit(\.prompt),
            agentID: edit(\.agentID),
            model: edit(\.model),
            effort: edit(\.effort),
            stepName: map.name,
            outputVar: edit(\.outputVar),
            listHint: String(localized: "trace.inspector.mapListHint", defaultValue: "A run variable; one item per line.", bundle: .module)
        )
    }
}
