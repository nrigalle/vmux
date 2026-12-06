import CmuxTrace
import Foundation

/// Turns workspace snapshots and session knowledge into row and popover values, with localized text.
@MainActor
struct WorkspacePresenter {
    let sessions: TraceSessionsModel
    let format: TraceFormat
    let now: Date

    private let contextWindows = ContextWindowSizes()
    /// Context share above which the popover warns.
    private static let highContextShare = 0.6

    /// The row for one workspace.
    func row(for workspace: TraceWorkspaceSnapshot, isSelected: Bool) -> WorkspaceRowValue {
        let status = TraceWorkspaceStatus(workspace: workspace) { sessions.session(onSurface: $0)?.lastActivityAt }
        let today = sessions.todayCost(inWorkspace: workspace.id)
        return WorkspaceRowValue(
            id: workspace.id,
            title: workspace.title,
            directory: workspace.directory,
            unreadCount: workspace.unreadCount,
            todayCost: today.usd > 0 ? format.cost(today) : nil,
            statusLine: agentsLine(for: workspace, status: status) ?? statusLine(status),
            isUrgent: status.isUrgent,
            isSelected: isSelected
        )
    }

    /// Summarize confirmed work separately from unknown activity; urgent input takes priority.
    private func agentsLine(for workspace: TraceWorkspaceSnapshot, status: TraceWorkspaceStatus) -> String? {
        let agents = workspace.agentPanels
        guard !status.isUrgent else { return nil }
        guard agents.count > 1 else { return nil }
        let working = agents.filter { $0.activity == .running }.count
        let unknown = agents.filter { $0.activity == .unknown }.count
        if unknown > 0 {
            return String.localizedStringWithFormat(
                String(localized: "trace.hub.agentsWorkingUnknown", defaultValue: "%lld agents, %lld working, %lld unknown", bundle: .module),
                Int64(agents.count), Int64(working), Int64(unknown)
            )
        }
        guard working > 0 else {
            return String.localizedStringWithFormat(String(localized: "trace.hub.agentsIdle", defaultValue: "%lld agents, idle", bundle: .module), Int64(agents.count))
        }
        return String.localizedStringWithFormat(
            String(localized: "trace.hub.agentsWorking", defaultValue: "%lld agents, %lld working", bundle: .module),
            Int64(agents.count), Int64(working)
        )
    }

    /// The details popover for one workspace.
    func details(for workspace: TraceWorkspaceSnapshot) -> WorkspaceDetailsValue {
        let today = sessions.todayCost(inWorkspace: workspace.id)
        let todaySummary = today.usd > 0
            ? String.localizedStringWithFormat(String(localized: "trace.workspace.todayCost", defaultValue: "%@ today", bundle: .module), format.cost(today))
            : String(localized: "trace.workspace.noAgentsToday", defaultValue: "No agents today", bundle: .module)
        return WorkspaceDetailsValue(
            workspaceID: workspace.id,
            title: workspace.title,
            todaySummary: todaySummary,
            meta: meta(for: workspace),
            agents: workspace.agentPanels.map(agent)
        )
    }

    private func agent(_ panel: TraceAgentPanel) -> WorkspaceDetailsValue.Agent {
        let session = panel.provider.flatMap { provider in
            sessions.session(onSurface: panel.panelID).flatMap { $0.id.provider == provider ? $0 : nil }
        }
        let title = session.flatMap { sessions.names[$0.id] ?? $0.automaticTitle ?? $0.firstPrompt }
        let providerName = panel.provider?.displayName
            ?? String(localized: "trace.agent.unknownIdentity", defaultValue: "Unknown agent", bundle: .module)
        let name = title.map { "\(providerName) · \($0)" } ?? providerName

        var parts: [String] = []
        var isContextHigh = false
        if let session {
            if let model = session.model { parts.append(modelName(model)) }
            if let tokens = session.contextTokens, let model = session.model {
                let share = contextWindows.usage(promptTokens: tokens, model: model)
                isContextHigh = share >= Self.highContextShare
                let percent = share.formatted(.percent.precision(.fractionLength(0)).locale(format.locale))
                parts.append(String.localizedStringWithFormat(String(localized: "trace.agent.context", defaultValue: "%@ context", bundle: .module), percent))
            }
            if let started = session.startedAt {
                parts.append(format.duration(now.timeIntervalSince(started)))
            }
            parts.append(String.localizedStringWithFormat(String(localized: "trace.cost.apiEquivalent", defaultValue: "%@ API eq.", bundle: .module), format.cost(session.usage.cost)))
        }
        return WorkspaceDetailsValue.Agent(
            id: panel.panelID,
            glyph: glyph(panel.activity),
            name: name,
            status: statusWord(panel.activity),
            detail: parts.joined(separator: " · "),
            isContextHigh: isContextHigh
        )
    }

    private func meta(for workspace: TraceWorkspaceSnapshot) -> String? {
        var parts: [String] = []
        if let branch = workspace.gitBranch { parts.append(workspace.isGitDirty ? "\(branch)*" : branch) }
        if let number = workspace.pullRequestNumber {
            parts.append(String.localizedStringWithFormat(String(localized: "trace.workspace.pullRequest", defaultValue: "PR #%lld open", bundle: .module), Int64(number)))
        }
        if !workspace.listeningPorts.isEmpty {
            parts.append(workspace.listeningPorts.map { ":\($0)" }.joined(separator: " "))
        } else if let directory = workspace.directory {
            parts.append(format.abbreviatedPath(directory))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func statusLine(_ status: TraceWorkspaceStatus) -> String {
        switch status {
        case let .needsInput(provider, detail):
            if let detail, !detail.isEmpty {
                return String.localizedStringWithFormat(String(localized: "trace.status.needsYouDetail", defaultValue: "%1$@ needs you: %2$@", bundle: .module), provider.displayName, detail)
            }
            return String.localizedStringWithFormat(String(localized: "trace.status.needsYou", defaultValue: "%@ needs you", bundle: .module), provider.displayName)
        case let .running(provider):
            return String.localizedStringWithFormat(String(localized: "trace.status.running", defaultValue: "%@ running", bundle: .module), provider.displayName)
        case let .unknown(provider):
            guard let provider else {
                return String(localized: "trace.status.identityUnknown", defaultValue: "Agent identity unknown", bundle: .module)
            }
            return String.localizedStringWithFormat(String(localized: "trace.status.unknown", defaultValue: "%@ status unknown", bundle: .module), provider.displayName)
        case let .idle(provider, since):
            if let since {
                return String.localizedStringWithFormat(
                    String(localized: "trace.status.idleFor", defaultValue: "%1$@ idle for %2$@", bundle: .module),
                    provider.displayName,
                    format.duration(now.timeIntervalSince(since))
                )
            }
            return String.localizedStringWithFormat(String(localized: "trace.status.idle", defaultValue: "%@ idle", bundle: .module), provider.displayName)
        case let .location(branch, directory):
            return [branch, directory.map(format.abbreviatedPath)].compactMap { $0 }.joined(separator: " · ")
        }
    }

    private func statusWord(_ activity: TraceAgentActivity) -> String {
        switch activity {
        case .needsInput: return String(localized: "trace.agentStatus.needsYou", defaultValue: "Needs you", bundle: .module)
        case .running: return String(localized: "trace.agentStatus.running", defaultValue: "Running", bundle: .module)
        case .unknown: return String(localized: "trace.agentStatus.unknown", defaultValue: "Unknown", bundle: .module)
        case .idle: return String(localized: "trace.agentStatus.idle", defaultValue: "Idle", bundle: .module)
        }
    }

    private func glyph(_ activity: TraceAgentActivity?) -> AgentGlyph.State {
        switch activity {
        case .needsInput: return .needsInput
        case .running: return .running
        case .idle: return .idle
        case .unknown, nil: return .none
        }
    }

    private func modelName(_ model: String) -> String {
        AgentModelOption.claudeModels.first { $0.modelID == model }?.displayName ?? model
    }
}
