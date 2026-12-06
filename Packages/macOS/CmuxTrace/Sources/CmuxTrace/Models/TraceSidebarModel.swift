public import Foundation
public import Observation

/// One window's sidebar: the page shown, the workspaces the app reported, and what is selected or open.
@MainActor
@Observable
public final class TraceSidebarModel {
    /// Page shown in the sidebar and the main area.
    public var page: TracePage = .terminals
    /// Workspaces in sidebar order, as last reported by the app.
    public private(set) var workspaces: [TraceWorkspaceSnapshot] = []
    /// Workspace selected in the app.
    public private(set) var selectedWorkspaceID: UUID?
    /// Workspace whose details popover is open.
    public var presentedWorkspaceID: UUID?
    /// Sheet open in this window, nil when none.
    public var sheet: TraceSheet?
    /// History session whose dashboard covers the terminals, nil when none.
    public var dashboardSessionID: SessionID?
    /// Workflow shown on the Workflows page.
    public var selectedWorkflowID: String?
    /// Whether the Workflows page edits the workflow or follows a run.
    public var workflowMode: WorkflowPageMode = .definition
    /// Run followed on the Workflows page; nil for the workflow's newest.
    public var selectedRunID: String?
    /// How the followed run is shown.
    public var runTab: WorkflowRunTab = .live
    /// Whether the step rail sits beside a run's terminals.
    public var isRunRailVisible = true
    /// Runs whose workspace is open, as the app reports them: only these can show terminals.
    public private(set) var liveRunIDs: Set<String> = []
    /// Where the Live view shows the run's terminals through the page, nil when it does not.
    public var runTerminalInsets: TraceInsets?
    /// Where the linked-sessions panel's preferences are kept: the workspaces it is hidden in, the
    /// link chosen in each, its width.
    public let settings: TraceSettings
    /// Whether the app's own right sidebar (files, find, dock) is open in this window. The panel
    /// never shares the right edge with it: while it is open the panel is hidden.
    public var isNativeRightSidebarVisible = false
    /// The conversation open in each team's hub, by link; none for the hub's chat list. Kept
    /// while the app runs, so coming back to a workspace finds its hub where it was left.
    public var hubConversations: [UUID: SessionLinkConversation] = [:]
    /// The team whose Details page covers the terminals, nil when none does.
    public var hubDetailsLinkID: UUID?
    /// What the person is writing in each conversation of each team's hub, by link then by
    /// conversation key. Kept while the app runs: a draft survives hiding the hub, changing
    /// workspace and going back to the list, and is cleared only once its message was accepted.
    public var hubDrafts: [UUID: [String: String]] = [:]
    /// Whether the sidebar's Workspaces header carries the panel's switch: only where the window
    /// has no title bar to hold it (the app's minimal mode). The app sets it.
    public var showsLinkPanelSwitchInSidebar = false
    /// Closes the app's own right sidebar; the app sets it. Showing the panel calls it.
    @ObservationIgnored public var closeNativeRightSidebar: (() -> Void)?
    /// The history list of this window.
    public let history: TraceHistoryModel
    /// App-wide session knowledge.
    public let sessions: TraceSessionsModel
    /// App-wide session links.
    public let links: TraceLinksModel

    /// Creates a sidebar model.
    /// - Parameters:
    ///   - sessions: The app-wide sessions model.
    ///   - links: The app-wide session links.
    ///   - settings: The person's preferences; nil keeps the panel's in memory only, for the
    ///     model's life, and creates no file.
    ///   - calendar: Calendar and time zone of the history's date filters.
    public init(
        sessions: TraceSessionsModel,
        links: TraceLinksModel = TraceLinksModel(),
        settings: TraceSettings? = nil,
        calendar: Calendar
    ) {
        self.sessions = sessions
        self.links = links
        // Without settings (previews, tests) the panel's preferences live and die with the
        // model, in memory: no defaults stand behind them, so nothing reaches the person's
        // preferences folder.
        self.settings = settings ?? TraceSettings()
        history = TraceHistoryModel(sessions: sessions, calendar: calendar)
    }

    /// Replaces the workspaces and selection; unchanged values leave observers untouched.
    public func update(workspaces newWorkspaces: [TraceWorkspaceSnapshot], selectedWorkspaceID newSelection: UUID?) {
        if newWorkspaces != workspaces { workspaces = newWorkspaces }
        if newSelection != selectedWorkspaceID { selectedWorkspaceID = newSelection }
        if let presented = presentedWorkspaceID, !newWorkspaces.contains(where: { $0.id == presented }) {
            presentedWorkspaceID = nil
        }
    }

    /// The selected workspace's links that have not ended, oldest first.
    public var selectedWorkspaceLinks: [SessionLink] {
        selectedWorkspaceID.map { links.activeLinks(inWorkspace: $0) } ?? []
    }

    /// The team whose Details page shows now: the one ``hubDetailsLinkID`` names, while it has
    /// not ended, belongs to the selected workspace and the Terminals page is on.
    public var hubDetailsLink: SessionLink? {
        guard page == .terminals, let linkID = hubDetailsLinkID, let link = links.link(linkID),
              link.state != .ended, link.workspaceID == selectedWorkspaceID else { return nil }
        return link
    }

    /// What the right edge shows for the selected workspace.
    public enum LinkPanelPresentation: Sendable, Equatable {
        /// The workspace has no linked sessions: nothing at all.
        case none
        /// The workspace has linked sessions but the panel is not drawn: the person hid it
        /// here, or the app's own right sidebar is open. The title bar's switch brings it back.
        case hidden(linkID: UUID)
        /// The panel shows this link.
        case panel(linkID: UUID)
    }

    /// What the right edge shows. The panel belongs to the workspace the person is in: it shows
    /// that workspace's link (the one chosen there, else its newest), is hidden where the person
    /// hid it or while the app's own right sidebar is open, and is absent in a workspace without
    /// linked sessions. With none running there, the newest team that ended there keeps it, so
    /// every saved chat stays in reach after the last team ends. While no team runs anywhere, a
    /// workspace without a team of its own shows the newest team that ended anywhere.
    public var linkPanelPresentation: LinkPanelPresentation {
        guard let workspaceID = selectedWorkspaceID else { return .none }
        let active = links.activeLinks(inWorkspace: workspaceID)
        let noTeamRuns = !links.links.contains { $0.state != .ended }
        guard let linkID = (active.first(where: { $0.id == settings.linkPanelChoices[workspaceID] }) ?? active.last)?.id
            ?? links.newestEndedTeam(inWorkspace: workspaceID)?.id
            ?? (noTeamRuns ? links.newestEndedTeam(inWorkspace: nil)?.id : nil) else { return .none }
        if settings.linkPanelHiddenWorkspaces.contains(workspaceID) || isNativeRightSidebarVisible { return .hidden(linkID: linkID) }
        return .panel(linkID: linkID)
    }

    /// What the panel's switch in the window's title bar offers for the selected workspace.
    public enum LinkPanelSwitch: Sendable, Equatable {
        /// The workspace has no linked sessions: the switch has nothing to show.
        case unavailable
        /// The hub is hidden. Meanwhile `unread` messages for the person wait in it, and
        /// `attention` sessions wait on them: two different things, never added up.
        case shows(unread: Int, attention: Int)
        /// The panel is open.
        case hides
    }

    /// The state of the title bar's switch for the selected workspace.
    public var linkPanelSwitch: LinkPanelSwitch {
        switch linkPanelPresentation {
        case .none: .unavailable
        case .hidden: .shows(unread: selectedWorkspaceLinks.reduce(0) { $0 + $1.unreadForOwner }, attention: linkAttentionCount)
        case .panel: .hides
        }
    }

    /// The link the panel shows, nil when it is hidden or absent; an ended one reads as ended.
    public var panelLink: SessionLink? {
        guard case let .panel(linkID) = linkPanelPresentation else { return nil }
        return links.team(linkID)
    }

    /// Members of the selected workspace's links that wait on the person: a question on screen,
    /// or their own draft holding a message. Shown on the title bar's switch while the panel is hidden.
    public var linkAttentionCount: Int {
        selectedWorkspaceLinks.reduce(0) { count, link in
            count + link.currentMembers.filter { links.waits[$0.panelID]?.needsPerson == true }.count
        }
    }

    /// Shows a link in the panel: makes it its workspace's choice, unfolds the panel there, and
    /// closes the app's own right sidebar when the link's workspace is the one on screen.
    public func showLink(_ link: SessionLink) {
        settings.linkPanelChoices[link.workspaceID] = link.id
        settings.linkPanelHiddenWorkspaces.remove(link.workspaceID)
        if link.workspaceID == selectedWorkspaceID, isNativeRightSidebarVisible { closeNativeRightSidebar?() }
    }

    /// Hides the panel in the selected workspace, or shows it again; nothing without linked
    /// sessions there. Showing it closes the app's own right sidebar, which kept it hidden.
    public func toggleLinkPanel() {
        guard let workspaceID = selectedWorkspaceID else { return }
        switch linkPanelPresentation {
        case .none:
            return
        case .panel:
            settings.linkPanelHiddenWorkspaces.insert(workspaceID)
        case .hidden:
            settings.linkPanelHiddenWorkspaces.remove(workspaceID)
            if isNativeRightSidebarVisible { closeNativeRightSidebar?() }
        }
    }

    /// The panel's width in points.
    public var linkPanelWidth: Double {
        get { settings.linkPanelWidth }
        set {
            // No cap (item 57): only the minimum; a width that is no number changes nothing.
            guard newValue.isFinite else { return }
            settings.linkPanelWidth = max(newValue, TraceSettings.linkPanelWidthRange.lowerBound)
        }
    }

    /// Replaces the runs whose workspace is open.
    public func update(liveRunIDs newRunIDs: Set<String>) {
        if newRunIDs != liveRunIDs { liveRunIDs = newRunIDs }
    }

    /// Workspaces with an agent waiting on a person, shown as a badge on the Terminals page switch.
    public var workspacesNeedingInput: Int {
        workspaces.reduce(0) { $0 + ($1.activity == .needsInput ? 1 : 0) }
    }

    /// Opens the New session sheet for a reported workspace; its folder is where sessions start.
    public func openNewSession(inWorkspace id: UUID) {
        guard let workspace = workspaces.first(where: { $0.id == id }) else { return }
        sheet = .newSession(NewSessionTarget(
            workspaceID: id,
            workspaceTitle: workspace.title,
            folder: workspace.directory ?? FileManager.default.homeDirectoryForCurrentUser.path
        ))
    }
}
