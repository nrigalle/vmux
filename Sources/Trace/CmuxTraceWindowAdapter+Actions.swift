import CmuxControlSocket
import CmuxTrace
import CmuxTraceUI
import CmuxWorkspaces
import Foundation

extension CmuxTraceWindowAdapter {
    /// The sidebar's actions, implemented with the window's `TabManager`.
    var actions: TraceSidebarActions {
        TraceSidebarActions(
            selectWorkspace: { [weak self] id in
                self?.showWorkspace(id)
            },
            focusTerminal: { [weak self] workspaceID, panelID in
                self?.focusTerminal(workspaceID: workspaceID, panelID: panelID)
            },
            addWorkspace: { [weak self] name, folder in
                self?.addWorkspace(name: name, folder: folder)
            },
            closeWorkspace: { [weak self] id in
                self?.closeWorkspace(id)
            },
            startSessions: { [weak self] request, workspaceID in
                self?.start(request, inWorkspace: workspaceID)
            },
            codexModels: {
                await Self.codexModels()
            },
            resumeSession: { [weak self] summary in
                self?.resume(summary)
            },
            useClassicSidebar: { [weak self] in
                self?.setEnabled(false)
            },
            renameWorkspace: { [weak self] workspaceID, name in
                self?.tabManager?.setCustomTitle(tabId: workspaceID, title: name.isEmpty ? nil : name)
            }
        )
    }

    /// Selects the workspace and focuses the panel: on the Terminals page, or in its run's Live view
    /// when the workspace belongs to a workflow run.
    func focusTerminal(workspaceID: UUID, panelID: UUID?) {
        revealTerminals(ofWorkspace: workspaceID)
        tabManager?.focusTab(workspaceID, surfaceId: panelID)
    }

    /// Makes a workspace's terminals visible and ready for the keyboard, before one of them is
    /// focused: every Trace page over them closes, and the page that shows them is selected, a
    /// run's Live view for a run's workspace. Shared by everything that brings a terminal forward, a notification click too.
    func revealTerminals(ofWorkspace workspaceID: UUID) {
        uncoverTerminals()
        if let runID = runtime.workflowSessions.runID(ofWorkspace: workspaceID) {
            sidebar.page = .workflows
            if let run = runtime.workflows.runs.first(where: { $0.runID == runID }) {
                sidebar.selectedWorkflowID = run.workflowID
            }
            sidebar.workflowMode = .runs
            sidebar.selectedRunID = runID
            sidebar.runTab = .live
        } else {
            sidebar.page = .terminals
        }
    }

    /// Selects the followed run's workspace while its Live view shows the terminals.
    func showRunTerminalsIfNeeded() {
        guard isEnabled, sidebar.page == .workflows, sidebar.runTerminalInsets != nil,
              let runID = sidebar.selectedRunID,
              let workspaceID = runtime.workflowSessions.openRunWorkspaces[runID],
              let tabManager, tabManager.selectedTabId != workspaceID else { return }
        tabManager.selectWorkspace(workspaceID)
    }

    /// Back on the Terminals page, leaves a run's workspace for one of the person's own: that page
    /// lists only those. With none left, the window's hidden stand-in takes the selection.
    func leaveRunWorkspaceIfNeeded() {
        guard isEnabled, sidebar.page == .terminals, let tabManager, let selected = tabManager.selectedTabId,
              runtime.workflowSessions.runID(ofWorkspace: selected) != nil else { return }
        if let own = tabManager.tabs.last(where: { runtime.workflowSessions.runID(ofWorkspace: $0.id) == nil }) {
            tabManager.selectWorkspace(own.id)
        } else {
            _ = tabManager.addWorkspaceIfActive(
                workingDirectory: FileManager.default.homeDirectoryForCurrentUser.path,
                initialSurface: .empty,
                inheritWorkingDirectory: false,
                autoWelcomeIfNeeded: false
            )
        }
    }

    /// Adds an empty workspace for a folder and selects it; the window's stand-in, no longer needed,
    /// closes.
    @discardableResult
    func addWorkspace(name: String, folder: String) -> Workspace? {
        guard let tabManager else { return nil }
        sidebar.page = .terminals
        let workspace = tabManager.addWorkspaceIfActive(
            title: name,
            titleSource: .user,
            workingDirectory: folder,
            initialSurface: .empty,
            inheritWorkingDirectory: false,
            autoWelcomeIfNeeded: false
        )
        if let workspace {
            for placeholder in tabManager.tabs where placeholder.id != workspace.id && placeholder.isTracePlaceholder {
                tabManager.closeWorkspace(placeholder, recordHistory: false)
            }
        }
        return workspace
    }

    /// Closes a workspace, asking first when something still runs in it. The window keeps a
    /// workspace: closing the last one leaves an empty home workspace in its place, removed again
    /// when the person cancels.
    func closeWorkspace(_ id: UUID) {
        guard let tabManager, let workspace = tabManager.tabs.first(where: { $0.id == id }) else { return }
        let replacement = tabManager.tabs.count == 1
            ? tabManager.addWorkspaceIfActive(
                workingDirectory: FileManager.default.homeDirectoryForCurrentUser.path,
                initialSurface: .empty,
                inheritWorkingDirectory: false,
                select: false,
                autoWelcomeIfNeeded: false
            )
            : nil
        if !tabManager.closeWorkspaceWithConfirmation(workspace), let replacement {
            tabManager.closeWorkspace(replacement, recordHistory: false)
        }
    }

    /// Opens a plain shell in the workspace's folder.
    func openTerminal(inWorkspace workspace: Workspace) {
        guard let pane = workspace.bonsplitController.focusedPaneId ?? workspace.bonsplitController.allPaneIds.first else { return }
        _ = workspace.newTerminalSurfaceOutcome(inPane: pane, focus: true, workingDirectory: workspace.currentDirectory)
    }

    /// Starts every session of the request as a terminal of the workspace and names them.
    func start(_ request: NewSessionRequest, inWorkspace workspaceID: UUID) {
        guard let tabManager, let workspace = tabManager.tabs.first(where: { $0.id == workspaceID }) else { return }
        sidebar.page = .terminals
        uncoverTerminals()
        tabManager.selectWorkspace(workspaceID)
        let sessions = sidebar.sessions
        for launch in request.launches() {
            guard let panelID = CmuxTraceTerminalLauncher().open(launch, in: workspace), let title = launch.title else { continue }
            Task {
                if let id = launch.sessionID {
                    await sessions.rename(id, to: title)
                } else {
                    await sessions.nameSession(onSurface: panelID, name: title)
                }
            }
        }
    }

    /// Focuses the session when an agent still runs it in this window, otherwise resumes it in
    /// the workspace of its folder, adding that workspace when none is open.
    func resume(_ summary: SessionSummary) {
        for workspace in sidebar.workspaces {
            for panel in workspace.agentPanels where sidebar.sessions.session(onSurface: panel.panelID)?.id == summary.id {
                focusTerminal(workspaceID: workspace.id, panelID: panel.panelID)
                return
            }
        }
        guard let tabManager else { return }
        let folder = summary.cwd ?? FileManager.default.homeDirectoryForCurrentUser.path
        let folderKey = URL(fileURLWithPath: folder).standardizedFileURL.path
        let existing = tabManager.tabs.first { URL(fileURLWithPath: $0.currentDirectory).standardizedFileURL.path == folderKey }
        guard let workspace = existing ?? addWorkspace(name: (folder as NSString).lastPathComponent, folder: folder) else { return }
        sidebar.page = .terminals
        uncoverTerminals()
        tabManager.selectWorkspace(workspace.id)
        let launch = AgentLaunch(
            resuming: summary,
            title: sidebar.sessions.names[summary.id],
            permissionMode: runtime.settings.sessionPermissionMode
        )
        CmuxTraceTerminalLauncher().open(launch, in: workspace)
    }

    /// Codex's models for the New session window, read from the Codex the app launches
    /// (``codexModelReading()``). Codex's own default (`model` at the top of its config) comes first. None when
    /// the list cannot be read.
    static func codexModels() async -> [AgentModelOption] {
        guard case let .listed(listed, _) = await codexModelReading() else { return AgentModelOption.codexChoices(listed: [], defaultModelID: nil) }
        let environment = ProcessInfo.processInfo.environment
        let codexHome = environment["CODEX_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        let configured = (try? Data(contentsOf: codexHome.appendingPathComponent("config.toml"))).flatMap { MobileTaskModelParser().codexConfiguredModel(from: $0) }
        return AgentModelOption.codexChoices(listed: listed, defaultModelID: configured)
    }

    /// Codex's list of models, read from the Codex the app starts:
    /// the one cmux's terminals ran last, else the one the person's own shell finds (see
    /// ``CmuxCodexModelList``). A list that cannot be read says why.
    static func codexModelReading() async -> CmuxCodexModelList.Reading {
        let environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser
        let state = AgentHookSessionDirectory.stateDirectory(environment: environment, homeDirectory: home)
        return await CmuxCodexModelList.live(environment: environment, home: home, hookState: state).read()
    }
}
