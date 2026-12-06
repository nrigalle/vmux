import CmuxNotifications
import CmuxTrace
import CmuxTraceUI
import SwiftUI

/// Mounts the Trace sidebar inside cmux's sidebar chrome, in place of the workspace list.
///
/// cmux keeps drawing everything around it (drag strip, minimal-mode controls, footer, border), so
/// this view only feeds workspace values to the sidebar model. It uses the same per-workspace
/// observations as the classic list, each change re-projecting one workspace.
struct CmuxTraceSidebarHost: View {
    let adapter: CmuxTraceWindowAdapter
    let tabManager: TabManager
    /// Workspaces in sidebar order; empty while the sidebar is hidden.
    let tabs: [Workspace]
    let isPresented: Bool
    let sidebarUnread: SidebarUnreadModel
    @State private var agentIndexRevision: UInt64 = 0

    var body: some View {
        let ids = tabs.map(\.id)
        let unread = sidebarUnread.snapshot
        let selectedID = tabManager.selectedTabId
        TraceSidebarView(
            model: adapter.sidebar,
            workflows: adapter.runtime.workflows,
            settings: adapter.runtime.settings,
            actions: adapter.actions
        ) {
            Color.clear.frame(height: SidebarWorkspaceListMetrics.firstRowTopOffset)
        } appFooter: {
            Color.clear.frame(height: SidebarWorkspaceListMetrics.bottomScrimHeight)
        }
        .sidebarProcessTitleObservations(ids: ids, models: tabs.map(\.sidebarProcessTitleObservation)) { id in
            refresh(id, unread: sidebarUnread.snapshot)
        }
        .sidebarAgentRuntimeObservations(ids: ids, models: tabs.map(\.sidebarAgentRuntimeObservation)) { id in
            refresh(id, unread: sidebarUnread.snapshot)
        }
        .sidebarWorkspaceObservations(ids: ids, workspaces: tabs, debouncedInterval: .milliseconds(40)) { id in
            refresh(id, unread: sidebarUnread.snapshot)
        }
        .onReceive(NotificationCenter.default.publisher(for: .sharedLiveAgentIndexDidChange)) { _ in
            agentIndexRevision &+= 1
        }
        .task(id: ReloadKey(
            ids: ids, selectedID: selectedID, unread: unread,
            agentIndexRevision: agentIndexRevision
        )) {
            adapter.reload(tabs: tabs, selectedID: selectedID, unread: unread, tabManager: tabManager)
        }
    }

    private func refresh(_ id: UUID, unread: SidebarUnreadSnapshot) {
        guard isPresented else { return }
        adapter.refreshWorkspace(id, tabs: tabs, selectedID: tabManager.selectedTabId, unread: unread)
    }

    /// Inputs whose change re-projects every workspace.
    private struct ReloadKey: Equatable {
        let ids: [UUID]
        let selectedID: UUID?
        let unread: SidebarUnreadSnapshot
        let agentIndexRevision: UInt64
    }
}
