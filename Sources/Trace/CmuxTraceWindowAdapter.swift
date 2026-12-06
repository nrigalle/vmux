import CmuxNotifications
import CmuxTrace
import CmuxTraceUI
import Foundation
import Observation
import SwiftUI

/// One window's Trace sidebar state and its bridge to the window's `TabManager`.
///
/// ContentView reads only ``isEnabled`` and ``coversTerminals``, which change on user action, so
/// the window root never re-renders for sidebar activity. Workspace values are projected here,
/// above the sidebar's list, and pushed into ``sidebar``.
@MainActor
@Observable
final class CmuxTraceWindowAdapter {
    /// `UserDefaults` key of the sidebar switch; absent means on.
    static let enabledDefaultsKey = "cmuxTrace.enabled"

    /// Whether this window shows the Trace sidebar instead of the classic one.
    private(set) var isEnabled: Bool
    /// The window's sidebar model.
    let sidebar: TraceSidebarModel
    /// Set in the lab's build only (`trace.debug.controls`): while true, the Trace layer
    /// builds what it tells assistive apps, so the lab can read and press its controls
    /// without a pointer. Nothing reads or sets it in a build the person uses.
    var labReadsControls = false

    @ObservationIgnored let runtime: CmuxTraceRuntime
    @ObservationIgnored private(set) weak var tabManager: TabManager?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let projector = CmuxTraceWorkspaceProjector()
    @ObservationIgnored private var snapshots: [UUID: TraceWorkspaceSnapshot] = [:]
    @ObservationIgnored private var order: [UUID] = []

    /// Creates the adapter of a new window on the app-wide runtime.
    convenience init() {
        self.init(runtime: .current, defaults: .standard)
    }

    init(runtime: CmuxTraceRuntime, defaults: UserDefaults) {
        self.runtime = runtime
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.enabledDefaultsKey) as? Bool ?? true
        // No `links:`: the package's default is an empty model that reads and writes no file, so
        // no team is ever loaded or shown.
        sidebar = TraceSidebarModel(sessions: runtime.sessions, settings: runtime.settings, calendar: .autoupdatingCurrent)
        // Each ends at the first notification after the window's adapter is gone.
        Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UserDefaults.didChangeNotification) {
                guard let self else { return }
                self.readEnabled()
            }
        }
        Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .cmuxTraceRunWorkspacesChanged) {
                guard let self else { return }
                self.reassignRunWorkspaces()
            }
        }
    }

    /// Whether a Trace page covers the terminals: the Workflows page, unless a run's Live view shows
    /// its terminals through it, or a session's dashboard. Covered terminals stop drawing and take
    /// no key, which is what lets a page sit where they were.
    var coversTerminals: Bool {
        isEnabled && ((sidebar.page == .workflows && sidebar.runTerminalInsets == nil) || sidebar.dashboardSessionID != nil)
    }

    /// Shows the terminals by closing the session dashboard. Called by everything that brings a
    /// terminal forward, since a terminal left covered would take no key.
    func uncoverTerminals() {
        sidebar.dashboardSessionID = nil
    }

    /// Shows a workspace because its row was clicked; the session dashboard closes.
    func showWorkspace(_ id: UUID) {
        sidebar.dashboardSessionID = nil
        tabManager?.selectWorkspace(id)
    }

    /// Room the terminals leave for Trace beside them: the run view's bars and rail on the
    /// Workflows page, none elsewhere.
    var terminalInsets: EdgeInsets {
        guard isEnabled else { return EdgeInsets() }
        if sidebar.page == .workflows, let insets = sidebar.runTerminalInsets {
            return EdgeInsets(top: insets.top, leading: insets.leading, bottom: insets.bottom, trailing: insets.trailing)
        }
        return EdgeInsets()
    }

    /// Turns the Trace sidebar on or off in every window.
    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.enabledDefaultsKey)
        readEnabled()
    }

    /// Connects the adapter to its window's workspaces, before the sidebar first reports them.
    func attach(_ tabManager: TabManager) {
        if self.tabManager !== tabManager { self.tabManager = tabManager }
        runtime.register(self)
    }

    /// Re-projects every workspace, after the list, the selection or unread state changed.
    func reload(tabs: [Workspace], selectedID: UUID?, unread: SidebarUnreadSnapshot, tabManager: TabManager) {
        self.tabManager = tabManager
        order = tabs.map(\.id)
        var fresh: [UUID: TraceWorkspaceSnapshot] = [:]
        for workspace in tabs {
            fresh[workspace.id] = projector.snapshot(of: workspace, unread: unread, workflowRunID: runtime.workflowSessions.runID(ofWorkspace: workspace.id))
        }
        snapshots = fresh
        publish(selectedID: selectedID)
        publishLiveRuns()
    }

    /// Re-projects one workspace after one of its observed values changed.
    func refreshWorkspace(_ id: UUID, tabs: [Workspace], selectedID: UUID?, unread: SidebarUnreadSnapshot) {
        guard let workspace = tabs.first(where: { $0.id == id }) else { return }
        let snapshot = projector.snapshot(of: workspace, unread: unread, workflowRunID: runtime.workflowSessions.runID(ofWorkspace: id))
        guard snapshots[id] != snapshot else { return }
        snapshots[id] = snapshot
        publish(selectedID: selectedID)
        Task { await runtime.sessions.refreshPlacements() }
    }

    private func publish(selectedID: UUID?) {
        sidebar.update(workspaces: order.compactMap { snapshots[$0] }, selectedWorkspaceID: selectedID)
    }

    /// Marks each workspace with the run it belongs to after the runner opened or closed one; the
    /// workspace list may have reported the workspace before the runner recorded it.
    private func reassignRunWorkspaces() {
        var changed = false
        for (id, snapshot) in snapshots {
            let runID = runtime.workflowSessions.runID(ofWorkspace: id)
            guard snapshot.workflowRunID != runID else { continue }
            snapshots[id] = snapshot.assigned(toRun: runID)
            changed = true
        }
        if changed { publish(selectedID: sidebar.selectedWorkspaceID) }
        publishLiveRuns()
    }

    /// Tells the sidebar which runs have an open workspace in this window.
    private func publishLiveRuns() {
        guard let tabManager else { return }
        let open = runtime.workflowSessions.openRunWorkspaces.filter { _, workspaceID in tabManager.tabs.contains { $0.id == workspaceID } }
        sidebar.update(liveRunIDs: Set(open.keys))
    }

    private func readEnabled() {
        let enabled = defaults.object(forKey: Self.enabledDefaultsKey) as? Bool ?? true
        if enabled != isEnabled { isEnabled = enabled }
    }
}
