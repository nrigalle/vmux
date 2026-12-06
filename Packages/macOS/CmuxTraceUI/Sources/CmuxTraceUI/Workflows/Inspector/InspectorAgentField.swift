import CmuxFoundation
import CmuxTrace
import SwiftUI

/// A step's agent: which of the workflow's agents runs it, shown as `Author · Claude · Opus 5.5`
/// with Edit agent, or its own Claude session when it names none.
struct InspectorAgentField: View {
    @Binding var agentID: String?
    /// The step's name, which a new agent takes.
    let stepName: String
    var label = String(localized: "trace.inspector.agent", defaultValue: "Agent", bundle: .module)

    @Environment(\.inspectorAgents) private var context

    var body: some View {
        let agent = agentID.flatMap { id in context.agents.first { $0.id == id } }
        InspectorField(
            label: label,
            hint: agent == nil
                ? String(localized: "trace.inspector.ownSessionHint", defaultValue: "Runs its own Claude session. Choose an agent to use Codex or to continue a conversation across steps.", bundle: .module)
                : nil
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: Binding(get: { agentID ?? "" }, set: choose)) {
                    ForEach(context.agents, id: \.id) { candidate in
                        Text(candidate.name).tag(candidate.id)
                    }
                    Divider()
                    Text(String(localized: "trace.inspector.ownSession", defaultValue: "Own Claude session", bundle: .module)).tag("")
                    Text(String(localized: "trace.inspector.newAgent", defaultValue: "New agent…", bundle: .module)).tag(Self.newAgentTag)
                }
                .labelsHidden()
                if let agent {
                    summary(agent)
                }
            }
        }
    }

    private static let newAgentTag = "\u{0}new"

    private func summary(_ agent: WorkflowAgent) -> some View {
        HStack(spacing: 10) {
            WorkflowProviderMark(provider: agent.provider)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(agent.name) · \(WorkflowAgentDescription(agent: agent, codexModels: context.codexModels).providerAndModel)")
                    .cmuxFont(size: 12, weight: .medium)
                    .foregroundStyle(Color.traceText)
                    .lineLimit(1)
                Button(String(localized: "trace.inspector.editAgent", defaultValue: "Edit agent…", bundle: .module)) {
                    context.editAgent(agent.id)
                }
                .buttonStyle(.plain)
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceAccentText)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(minHeight: 60)
        .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(Color.traceControl.opacity(0.6)))
    }

    private func choose(_ tag: String) {
        if tag == Self.newAgentTag {
            if let id = context.newAgent(stepName) {
                agentID = id
                context.editAgent(id)
            }
        } else {
            agentID = tag.isEmpty ? nil : tag
        }
    }
}
