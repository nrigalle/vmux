import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The line between two steps; while editing it carries the button that inserts a block there.
struct WorkflowConnector: View {
    /// Inserts a block of the chosen kind here; nil during a run.
    let insert: ((WorkflowBlockKind) -> Void)?

    @State private var isChoosing = false

    var body: some View {
        VStack(spacing: 0) {
            line(14)
            if let insert {
                Button {
                    isChoosing = true
                } label: {
                    Image(systemName: "plus")
                        .cmuxFont(size: 9, weight: .bold)
                        .foregroundStyle(Color.traceSecondary)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.traceSurface))
                        .overlay(Circle().strokeBorder(Color.traceSeparator))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "trace.workflow.addStep", defaultValue: "Add a step here", bundle: .module))
                .popover(isPresented: $isChoosing, arrowEdge: .trailing) {
                    WorkflowInsertionPicker(
                        choose: { kind in
                            isChoosing = false
                            insert(kind)
                        },
                        dismiss: { isChoosing = false }
                    )
                }
            } else {
                line(20)
            }
            line(14)
        }
    }

    private func line(_ height: CGFloat) -> some View {
        Rectangle()
            .fill(Color.traceSeparator)
            .frame(width: 1, height: height)
    }
}
