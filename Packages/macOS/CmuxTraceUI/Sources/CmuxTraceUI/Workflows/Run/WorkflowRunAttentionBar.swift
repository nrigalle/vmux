import CmuxFoundation
import SwiftUI

/// The 40 pt bar shown while agents wait on the person: one question at a time, oldest first,
/// with arrows between them and Answer, which brings that agent's terminal forward without
/// sending anything.
struct WorkflowRunAttentionBar: View {
    let items: [WorkflowRunAttention]
    let answer: (WorkflowRunAttention) -> Void

    @State private var selected: WorkflowSelection?

    var body: some View {
        let index = selected.flatMap { target in items.firstIndex { $0.target == target } } ?? 0
        let item = items[min(index, items.count - 1)]
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .cmuxFont(size: 16)
                .foregroundStyle(Color.traceAttention)
            if items.count > 1 {
                Text(String.localizedStringWithFormat(
                    String(localized: "trace.run.needYouPosition", defaultValue: "%1$lld need you · %2$lld/%3$lld", bundle: .module),
                    Int64(items.count),
                    Int64(index + 1),
                    Int64(items.count)
                ))
                .cmuxFont(size: 13)
                .foregroundStyle(Color.traceSecondary)
                .fixedSize()
            }
            Text(item.asker + ":")
                .cmuxFont(size: 13, weight: .semibold)
                .foregroundStyle(Color.traceText)
                .fixedSize()
            Text(item.question)
                .cmuxFont(size: 13)
                .foregroundStyle(Color.traceText)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            if items.count > 1 {
                TraceIconButton(
                    systemImage: "chevron.left",
                    help: String(localized: "trace.run.previousQuestion", defaultValue: "Previous question", bundle: .module)
                ) {
                    selected = items[(index - 1 + items.count) % items.count].target
                }
                TraceIconButton(
                    systemImage: "chevron.right",
                    help: String(localized: "trace.run.nextQuestion", defaultValue: "Next question", bundle: .module)
                ) {
                    selected = items[(index + 1) % items.count].target
                }
            }
            Button(String(localized: "trace.run.answer", defaultValue: "Answer", bundle: .module)) {
                answer(item)
            }
            .buttonStyle(TraceButtonStyle(kind: .primary))
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Color.traceSurface)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.traceSeparator).frame(height: 1) }
    }
}
