import Combine
import CmuxTrace
import CmuxTraceUI
import SwiftUI

/// The Trace layer over a window's main area: the Workflows page, a session's dashboard, or the
/// selected workspace's empty state, and the window's Trace sheets. It lets clicks through to the terminals whenever it draws
/// nothing.
///
/// Always mounted while Trace is on, unlike the sidebar, so it attaches the window's workspaces to
/// the adapter and answers New Workspace and reveal-terminal requests.
struct CmuxTraceContentHost: View {
    let adapter: CmuxTraceWindowAdapter
    let tabManager: TabManager
    /// The selected workspace, nil while none is; passed apart so selection changes re-render.
    let workspace: Workspace?

    /// Whether the selected workspace has no panel; follows its panels without observing the
    /// whole workspace, whose other changes would re-render this view for nothing.
    @State private var isWorkspaceEmpty = false

    var body: some View {
        ZStack {
            Color.clear.allowsHitTesting(false)
            if adapter.sidebar.page == .workflows {
                WorkflowPage(model: adapter.sidebar, workflows: adapter.runtime.workflows) {
                    await CmuxTraceWindowAdapter.codexModels()
                }
            } else if let sessionID = adapter.sidebar.dashboardSessionID {
                SessionDashboardView(model: adapter.sidebar, actions: adapter.actions, sessionID: sessionID)
            } else if isWorkspaceEmpty, let workspace, workspace.customTitle == nil {
                TraceNoWorkspaceView(
                    addWorkspace: { adapter.sidebar.sheet = .addWorkspace },
                    openTerminal: { adapter.openTerminal(inWorkspace: workspace) }
                )
                .background(Color(nsColor: GhosttyBackgroundTheme.currentColor()))
            } else if isWorkspaceEmpty, let workspace {
                TraceEmptyWorkspaceView(
                    title: workspace.title,
                    folder: workspace.currentDirectory,
                    newSession: {
                        adapter.sidebar.sheet = .newSession(NewSessionTarget(
                            workspaceID: workspace.id,
                            workspaceTitle: workspace.title,
                            folder: workspace.currentDirectory
                        ))
                    },
                    newTerminal: { adapter.openTerminal(inWorkspace: workspace) }
                )
                .background(Color(nsColor: GhosttyBackgroundTheme.currentColor()))
            }
        }
        #if CMUX_TRACE_LAB
        // The lab's switch (see the adapter): SwiftUI builds what it tells assistive apps
        // only while one runs, or while it is told so here.
        .transformEnvironment(\.accessibilityEnabled) { isOn in
            if adapter.labReadsControls { isOn = true }
        }
        #endif
        .modifier(TraceSheetsModifier(model: adapter.sidebar, settings: adapter.runtime.settings, actions: adapter.actions))
        .onAppear { adapter.attach(tabManager) }
        .onReceive(NotificationCenter.default.publisher(for: .cmuxTraceAddWorkspaceRequested, object: tabManager)) { _ in
            adapter.sidebar.page = .terminals
            adapter.sidebar.sheet = .addWorkspace
        }
        .onChange(of: adapter.sidebar.runTerminalInsets != nil) { _, _ in adapter.showRunTerminalsIfNeeded() }
        .onChange(of: adapter.sidebar.selectedRunID) { _, _ in adapter.showRunTerminalsIfNeeded() }
        .onChange(of: adapter.sidebar.liveRunIDs) { _, _ in adapter.showRunTerminalsIfNeeded() }
        .onChange(of: adapter.sidebar.page) { _, _ in adapter.leaveRunWorkspaceIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: .cmuxTraceRevealTerminal, object: tabManager)) { notification in
            guard let target = notification.userInfo?[CmuxTraceTerminalTarget.userInfoKey] as? CmuxTraceTerminalTarget else { return }
            adapter.focusTerminal(workspaceID: target.workspaceID, panelID: target.panelID)
        }
        .task(id: workspace?.id) {
            guard let workspace else {
                isWorkspaceEmpty = false
                return
            }
            for await isEmpty in workspace.panelsPublisher.map(\.isEmpty).removeDuplicates().values {
                isWorkspaceEmpty = isEmpty
            }
        }
    }
}
