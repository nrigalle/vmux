import CmuxFoundation
import CmuxNotifications
import CmuxSidebar
import CmuxTrace
import Foundation

/// Copies what the Trace sidebar shows out of a live `Workspace` into a value.
///
/// Runs above the sidebar's list, once per workspace change, so rows never touch app objects.
@MainActor
struct CmuxTraceWorkspaceProjector {
    /// Agent lifecycle keys cmux's hooks write, mapped to the CLI they belong to.
    private static let agentKeys: [(key: String, provider: SessionProvider)] = [
        ("claude_code", .claude),
        ("codex", .codex),
    ]

    /// The sidebar value of `workspace`.
    /// - Parameters:
    ///   - workspace: The workspace.
    ///   - unread: The window's unread notifications.
    ///   - workflowRunID: The workflow run the workspace was opened for, nil for none.
    func snapshot(of workspace: Workspace, unread: SidebarUnreadSnapshot, workflowRunID: String?) -> TraceWorkspaceSnapshot {
        let summary = unread.summaryByWorkspaceId[workspace.id]
        let directory = workspace.currentDirectory.isEmpty ? nil : workspace.currentDirectory
        return TraceWorkspaceSnapshot(
            id: workspace.id,
            title: workspace.title,
            directory: directory,
            gitBranch: workspace.gitBranch?.branch,
            isGitDirty: workspace.gitBranch?.isDirty ?? false,
            pullRequestNumber: workspace.pullRequest?.number,
            listeningPorts: workspace.listeningPorts,
            unreadCount: summary?.unreadCount ?? 0,
            latestNotificationText: summary?.latestNotificationText,
            isPinned: workspace.isPinned,
            agentPanels: agentPanels(of: workspace),
            isPlaceholder: workspace.isTracePlaceholder && workflowRunID == nil,
            workflowRunID: workflowRunID
        )
    }

    private func agentPanels(of workspace: Workspace) -> [TraceAgentPanel] {
        let terminalIDs = Set(workspace.panels.keys.filter { workspace.terminalPanel(for: $0) != nil })
        let index = SharedLiveAgentIndex.shared.index
        var entries: [UUID: RestorableAgentSessionIndex.Entry] = [:]
        for panelID in terminalIDs {
            guard index?.hasAmbiguousPanel(panelID) != true else { continue }
            entries[panelID] = index?.exactEntry(workspaceId: workspace.id, panelId: panelID)
        }
        return Self.agentPanels(
            terminalIDs: terminalIDs,
            lifecycle: workspace.agentLifecycleStatesByPanelId,
            entries: entries,
            currentIdentity: { AgentPIDProcessIdentity(pid: $0) }
        )
    }

    /// Emit at most one agent per open terminal, keeping unresolved identity/activity explicit.
    static func agentPanels(
        terminalIDs: Set<UUID>,
        lifecycle: [UUID: [String: AgentHibernationLifecycleState]],
        entries: [UUID: RestorableAgentSessionIndex.Entry],
        currentIdentity: (Int32) -> AgentPIDProcessIdentity?
    ) -> [TraceAgentPanel] {
        terminalIDs.sorted { $0.uuidString < $1.uuidString }.compactMap { panelID in
            let states = lifecycle[panelID] ?? [:]
            var candidates = Set(Self.agentKeys.compactMap { states[$0.key] == nil ? nil : $0.provider })
            if let entry = entries[panelID], let provider = SessionProvider(rawValue: entry.snapshot.kind.rawValue) {
                candidates.insert(provider)
                // The cache supplies session ownership; only its exact still-live PID generation
                // can establish current activity. Never scan the process tree while projecting.
                if entry.processLiveness == .running {
                    let matches = entry.agentProcessIdentities.values.filter {
                        currentIdentity($0.pid) == $0
                    }
                    if !matches.isEmpty {
                        let hookIsCurrent = matches.contains {
                            entry.updatedAt >= TimeInterval($0.startSeconds) + TimeInterval($0.startMicroseconds) / 1_000_000
                        }
                        // Upstream's `.backgroundWorkPending` (turn over, a background task
                        // alive) reads as at rest; see ``activity(_:)``.
                        let reported = entry.lifecycle.map(Self.activity)
                        let activity = hookIsCurrent ? reported ?? .unknown : .unknown
                        return TraceAgentPanel(panelID: panelID, provider: provider, activity: activity)
                    }
                }
            }
            guard !candidates.isEmpty else { return nil }
            return TraceAgentPanel(panelID: panelID, candidateProviders: candidates)
        }
    }

    /// What the sidebar calls a hook-reported agent state. An agent whose turn ended while a
    /// background task still runs (`.backgroundWorkPending`) waits on nothing from the person
    /// and does no turn of its own, so the sidebar shows it at rest; hibernation still treats
    /// it as busy (upstream's `allowsHibernation`).
    static func activity(_ state: AgentHibernationLifecycleState) -> TraceAgentActivity {
        switch state {
        case .unknown: return .unknown
        case .running: return .running
        case .idle, .backgroundWorkPending: return .idle
        case .needsInput: return .needsInput
        }
    }
}
