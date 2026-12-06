import CmuxTrace
import SwiftUI

/// An approval: the message shown when the run stops for you.
struct ApprovalInspector: View {
    let approval: ApprovalBlock
    let update: (ApprovalBlock) -> Void

    var body: some View {
        let edit = InspectorBinding(block: approval, update: update)
        InspectorField(label: String(localized: "trace.inspector.message", defaultValue: "Message", bundle: .module)) {
            InspectorTextBox(text: edit(\.message), height: 80)
        }
    }
}
