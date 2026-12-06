import CmuxWorkspaces
import Foundation

/// How workspaces behave under Trace: a workspace is a folder that holds sessions. It starts
/// empty and stays open, empty, when its last session closes, until the person closes it.
extension TabManager {
    /// Whether this window follows the Trace workspace model.
    var traceKeepsEmptyWorkspaces: Bool {
        UserDefaults.standard.object(forKey: CmuxTraceWindowAdapter.enabledDefaultsKey) as? Bool ?? true
    }

    /// How a new window's first workspace starts: empty under Trace, unless a command must run in it.
    func traceInitialSurface(terminalInput: String?) -> NewWorkspaceInitialSurface {
        traceKeepsEmptyWorkspaces && terminalInput == nil ? .empty : .terminal
    }

    /// How a restored workspace starts: empty under Trace when it was saved without panels.
    func traceInitialSurface(restoring snapshot: SessionWorkspaceSnapshot) -> NewWorkspaceInitialSurface {
        traceKeepsEmptyWorkspaces && snapshot.panels.isEmpty ? .empty : .terminal
    }

    /// Name of an empty workspace nobody named: its folder's name, `~` for the home folder.
    func traceFolderTitle(_ folder: String?) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let folder, !folder.isEmpty, URL(fileURLWithPath: folder).standardizedFileURL.path != home else { return "~" }
        return (folder as NSString).lastPathComponent
    }

    /// Reveals a workspace's terminals when something outside Trace brings one forward (a
    /// notification click, Jump to Latest Unread), as every Trace path does: the Workflows page
    /// or a dashboard would keep it covered.
    func traceRevealTerminals(ofWorkspace workspaceID: UUID) {
        guard CmuxTraceRuntime.isCreated else { return }
        CmuxTraceRuntime.current.windowAdapters.first { $0.tabManager === self }?.revealTerminals(ofWorkspace: workspaceID)
    }

    /// Under Trace, New Workspace asks for a folder and a name instead of opening a terminal: hands
    /// the request to the window's Trace layer. Returns whether it did.
    func traceRequestAddWorkspace() -> Bool {
        guard traceKeepsEmptyWorkspaces else { return false }
        NotificationCenter.default.post(name: .cmuxTraceAddWorkspaceRequested, object: self)
        return true
    }
}

extension Workspace {
    /// Whether this is a window's stand-in under Trace: nobody named it and nothing is open in it.
    /// A window always holds a workspace; this one is hidden so the window reads as having none.
    var isTracePlaceholder: Bool {
        customTitle == nil && panels.isEmpty
    }

    /// Whether a workflow run owns this workspace. Its sessions belong to the run, which cannot
    /// continue after a restart, so cmux does not restore it.
    var isTraceWorkflowRun: Bool {
        // Session snapshots are taken on the main thread, where the Trace runtime lives.
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated {
            CmuxTraceRuntime.isCreated && CmuxTraceRuntime.current.workflowSessions.runID(ofWorkspace: id) != nil
        }
    }
}

extension Notification.Name {
    /// Posted with a `TabManager` as object when its window should open the New workspace sheet.
    static let cmuxTraceAddWorkspaceRequested = Notification.Name("cmuxTrace.addWorkspaceRequested")
}
