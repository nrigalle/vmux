import CmuxFoundation
import CmuxTrace
import SwiftUI

/// Send message: which agent it goes to, the message (earlier steps' outputs inserted by name), and
/// whether the run waits for the reply. The message continues the agent's conversation, reopened
/// first when its session is closed.
struct MessageInspector: View {
    let message: MessageBlock
    /// Steps before this one, whose outputs the message can insert.
    let earlierBlocks: [WorkflowBlock]
    let update: (MessageBlock) -> Void

    @Environment(\.inspectorAgents) private var context

    var body: some View {
        let edit = InspectorBinding(block: message, update: update)
        let target = context.agents.first { $0.id == message.targetAgentID }
        InspectorField(label: String(localized: "trace.message.to", defaultValue: "To", bundle: .module)) {
            Picker("", selection: edit(\.targetAgentID)) {
                if target == nil {
                    Text(String(localized: "trace.message.chooseAgent", defaultValue: "Choose an agent", bundle: .module)).tag(message.targetAgentID)
                }
                ForEach(context.agents, id: \.id) { agent in
                    Text("\(agent.name) · \(agent.provider.displayName)").tag(agent.id)
                }
            }
            .labelsHidden()
        }
        InspectorField(
            label: String(localized: "trace.message.text", defaultValue: "Message", bundle: .module),
            hint: String(localized: "trace.message.textHint", defaultValue: "Sent as if you typed it in the agent's terminal, then Enter.", bundle: .module)
        ) {
            VStack(alignment: .leading, spacing: 8) {
                InspectorTextBox(text: edit(\.text), height: 160)
                insertedOutputs
                insertMenu
            }
        }
        InspectorField(label: String(localized: "trace.message.after", defaultValue: "After sending", bundle: .module)) {
            Picker("", selection: edit(\.waitsForReply)) {
                Text(String(localized: "trace.message.waitReply", defaultValue: "Wait for reply", bundle: .module)).tag(true)
                Text(String(localized: "trace.message.continue", defaultValue: "Continue immediately", bundle: .module)).tag(false)
            }
            .labelsHidden()
        }
        if message.waitsForReply {
            InspectorField(
                label: String(localized: "trace.message.goal", defaultValue: "Reply must achieve", bundle: .module),
                hint: String(localized: "trace.message.goalHint", defaultValue: "Optional. The judge checks the reply against it; leave empty to accept any reply.", bundle: .module)
            ) {
                InspectorTextBox(text: Binding { message.goal ?? "" } set: { goal in
                    var copy = message
                    copy.goal = goal.isEmpty ? nil : goal
                    update(copy)
                }, height: 64)
            }
            InspectorField(label: String(localized: "trace.inspector.outputVar", defaultValue: "Keep the result as", bundle: .module)) {
                InspectorVariableField(name: edit(\.outputVar))
            }
        }
        if let target {
            Text(String.localizedStringWithFormat(
                String(localized: "trace.message.continues", defaultValue: "Continues %@'s session. Reopens it first when it is closed.", bundle: .module),
                target.name
            ))
            .cmuxFont(size: 11)
            .foregroundStyle(Color.traceTertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Outputs the message inserts, by step name, each removable.
    @ViewBuilder
    private var insertedOutputs: some View {
        let inserted = earlierBlocks.filter { message.text.contains(token(for: $0)) }
        if !inserted.isEmpty {
            FlowChips(items: inserted.map { block in
                (id: block.id, title: String.localizedStringWithFormat(
                    String(localized: "trace.message.outputOf", defaultValue: "%@ › Answer", bundle: .module),
                    block.name
                ))
            }) { id in
                guard let block = earlierBlocks.first(where: { $0.id == id }) else { return }
                var copy = message
                copy.text = copy.text.replacingOccurrences(of: token(for: block), with: "")
                update(copy)
            }
        }
    }

    private var insertMenu: some View {
        Menu {
            ForEach(earlierBlocks, id: \.id) { block in
                Button(block.name) {
                    var copy = message
                    copy.text += (copy.text.isEmpty || copy.text.hasSuffix("\n") ? "" : "\n") + token(for: block)
                    update(copy)
                }
            }
        } label: {
            Text(String(localized: "trace.message.insertOutput", defaultValue: "Insert output…", bundle: .module))
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceAccentText)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(earlierBlocks.isEmpty)
    }

    /// The text that inserts a step's answer when the message is sent.
    private func token(for block: WorkflowBlock) -> String {
        "${blocks.\(block.id).output}"
    }
}

/// Removable chips that wrap onto new lines.
private struct FlowChips: View {
    let items: [(id: String, title: String)]
    let remove: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.id) { item in
                HStack(spacing: 4) {
                    Text(item.title)
                        .cmuxFont(size: 12, weight: .medium)
                        .foregroundStyle(Color.traceText)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Button {
                        remove(item.id)
                    } label: {
                        Image(systemName: "xmark")
                            .cmuxFont(size: 9, weight: .semibold)
                            .foregroundStyle(Color.traceSecondary)
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "trace.message.removeOutput", defaultValue: "Remove from the message", bundle: .module))
                }
                .padding(.horizontal, 6)
                .frame(height: 22)
                .frame(maxWidth: 260, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.traceSelection))
            }
        }
    }
}
