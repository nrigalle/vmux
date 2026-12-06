public import Foundation

/// A cmux workspace as the sidebar shows it, copied out of the app's live objects.
///
/// Built by the app above the list, one value per workspace, so rows never observe app state.
public struct TraceWorkspaceSnapshot: Identifiable, Sendable, Hashable {
    /// Workspace id.
    public let id: UUID
    /// Display title.
    public let title: String
    /// Working directory of the focused terminal.
    public let directory: String?
    /// Git branch of that directory.
    public let gitBranch: String?
    /// Whether the working tree has uncommitted changes.
    public let isGitDirty: Bool
    /// Open pull request number for the branch.
    public let pullRequestNumber: Int?
    /// TCP ports listened on by processes of the workspace.
    public let listeningPorts: [Int]
    /// Unread notifications.
    public let unreadCount: Int
    /// Text of the latest notification.
    public let latestNotificationText: String?
    /// Whether the workspace is pinned in cmux.
    public let isPinned: Bool
    /// Terminal panels running an agent.
    public let agentPanels: [TraceAgentPanel]
    /// Whether this is the window's stand-in: unnamed and empty, kept because a window always holds
    /// a workspace. The list leaves it out, so the person sees no workspace.
    public let isPlaceholder: Bool
    /// The workflow run this workspace belongs to, nil for a workspace the person made. The
    /// Terminals list leaves run workspaces out: the Workflows page shows them under their workflow.
    public let workflowRunID: String?

    /// Creates a snapshot.
    public init(
        id: UUID,
        title: String,
        directory: String?,
        gitBranch: String?,
        isGitDirty: Bool,
        pullRequestNumber: Int?,
        listeningPorts: [Int],
        unreadCount: Int,
        latestNotificationText: String?,
        isPinned: Bool,
        agentPanels: [TraceAgentPanel],
        isPlaceholder: Bool = false,
        workflowRunID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.directory = directory
        self.gitBranch = gitBranch
        self.isGitDirty = isGitDirty
        self.pullRequestNumber = pullRequestNumber
        self.listeningPorts = listeningPorts
        self.unreadCount = unreadCount
        self.latestNotificationText = latestNotificationText
        self.isPinned = isPinned
        self.agentPanels = agentPanels
        self.isPlaceholder = isPlaceholder
        self.workflowRunID = workflowRunID
    }

    /// The same snapshot, assigned to a workflow run, or to none.
    public func assigned(toRun runID: String?) -> TraceWorkspaceSnapshot {
        TraceWorkspaceSnapshot(
            id: id,
            title: title,
            directory: directory,
            gitBranch: gitBranch,
            isGitDirty: isGitDirty,
            pullRequestNumber: pullRequestNumber,
            listeningPorts: listeningPorts,
            unreadCount: unreadCount,
            latestNotificationText: latestNotificationText,
            isPinned: isPinned,
            agentPanels: agentPanels,
            isPlaceholder: isPlaceholder && runID == nil,
            workflowRunID: runID
        )
    }

    /// The most urgent activity among the workspace's agents, nil when none runs.
    public var activity: TraceAgentActivity? {
        agentPanels.map(\.activity).max { $0.priority < $1.priority }
    }
}
