import CmuxFoundation
import CmuxTrace
import SwiftUI

/// Popover with a workspace's spend, location and agents, and the actions to open a terminal or
/// start a session.
struct WorkspaceDetailsView: View {
    let value: WorkspaceDetailsValue
    let openTerminal: (UUID?) -> Void
    let newSession: () -> Void
    /// Opens the window that links the workspace's sessions.
    let linkSessions: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(value.title)
                    .cmuxFont(size: 13, weight: .semibold)
                    .foregroundStyle(Color.traceText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(value.todaySummary)
                    .cmuxFont(size: 12, monospacedDigit: true)
                    .foregroundStyle(Color.traceSecondary)
            }
            if let meta = value.meta {
                Text(meta)
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.top, -8)
            }
            if !value.agents.isEmpty {
                Divider().overlay(Color.traceSeparator)
                Text(String(localized: "trace.workspace.agents", defaultValue: "Agents", bundle: .module))
                    .cmuxFont(size: 11, weight: .semibold)
                    .foregroundStyle(Color.traceTertiary)
                    .padding(.bottom, -4)
                ForEach(value.agents) { agent in
                    agentRow(agent)
                }
            }
            HStack(spacing: 8) {
                Button(String(localized: "trace.workspace.openTerminal", defaultValue: "Open terminal", bundle: .module)) {
                    openTerminal(value.agents.first?.id)
                }
                .buttonStyle(TraceButtonStyle(kind: .secondary))
                // Team mode removed: no team can be started.
                if TraceTeamMode.isEnabled {
                    Button(action: linkSessions) {
                        Label(String(localized: "trace.link.menu", defaultValue: "Start a team…", bundle: .module), systemImage: "person.2")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(TraceButtonStyle(kind: .secondary))
                }
                Spacer(minLength: 0)
                Button(String(localized: "trace.newSession.title", defaultValue: "New session", bundle: .module), action: newSession)
                    .buttonStyle(TraceButtonStyle(kind: .primary))
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private func agentRow(_ agent: WorkspaceDetailsValue.Agent) -> some View {
        Button {
            openTerminal(agent.id)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                AgentGlyph(state: agent.glyph)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(agent.name)
                            .cmuxFont(size: 13, weight: .medium)
                            .foregroundStyle(Color.traceText)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(agent.status)
                            .cmuxFont(size: 12, weight: .medium)
                            .foregroundStyle(statusColor(agent.glyph))
                    }
                    .frame(height: 18)
                    Text(agent.detail)
                        .cmuxFont(size: 12)
                        .foregroundStyle(agent.isContextHigh ? Color.traceAttention : Color.traceSecondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func statusColor(_ glyph: AgentGlyph.State) -> Color {
        switch glyph {
        case .needsInput: return .traceAttention
        case .running: return .traceRunning
        case .idle, .none: return .traceTertiary
        }
    }
}
