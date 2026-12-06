import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The workflow's agents in the inspector: one 52 pt row each, then the editor of the one chosen.
struct WorkflowAgentRoster: View {
    let agents: [WorkflowAgent]
    let codexModels: [AgentModelOption]
    let open: (String) -> Void
    let add: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(String(localized: "trace.agent.roster", defaultValue: "Agents", bundle: .module))
                    .cmuxFont(size: 15, weight: .semibold)
                    .foregroundStyle(Color.traceText)
                Spacer(minLength: 0)
                TraceIconButton(
                    systemImage: "plus",
                    help: String(localized: "trace.agent.add", defaultValue: "Add an agent", bundle: .module),
                    size: TraceMetrics.controlHeight,
                    action: add
                )
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            if agents.isEmpty {
                Text(String(localized: "trace.agent.none", defaultValue: "No agent yet. An agent is a Claude or Codex conversation that steps give work to and continue.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(agents, id: \.id) { agent in
                            WorkflowAgentRow(agent: agent, detail: WorkflowAgentDescription(agent: agent, codexModels: codexModels).providerAndModel) {
                                open(agent.id)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                }
            }
        }
    }
}

/// An agent of the roster: its name, then its provider and model.
private struct WorkflowAgentRow: View {
    let agent: WorkflowAgent
    let detail: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                WorkflowProviderMark(provider: agent.provider)
                VStack(alignment: .leading, spacing: 2) {
                    Text(agent.name)
                        .cmuxFont(size: 13, weight: .semibold)
                        .foregroundStyle(Color.traceText)
                        .lineLimit(1)
                    Text(detail)
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .cmuxFont(size: 10, weight: .semibold)
                    .foregroundStyle(Color.traceTertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 52)
            .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(isHovering ? Color.traceHover.opacity(0.6) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
