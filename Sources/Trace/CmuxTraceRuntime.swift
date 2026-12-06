import AppKit
import CmuxTrace
import Foundation

/// App-wide Trace services shared by every window: the session index, its models and preferences.
///
/// The app's composition root is `AppDelegate`; a stored property there would be an upstream edit
/// the fork would carry through every rebase, so the runtime is created lazily here, once per process.
@MainActor
final class CmuxTraceRuntime {
    static let current = CmuxTraceRuntime()
    /// Whether ``current`` exists yet, so code that only asks about Trace state never creates it.
    private(set) static var isCreated = false

    /// Priced sessions, pins, names and placements.
    let sessions: TraceSessionsModel
    /// Sidebar preferences.
    let settings: TraceSettings
    /// Workflows, their runs and their schedules.
    let workflows: TraceWorkflowsModel
    /// Opens workflow sessions as terminals and knows which workspaces belong to runs.
    let workflowSessions: CmuxWorkflowSessionRunner
    /// Renames a session's tab when the session is renamed.
    let tabTitles: CmuxTabTitleFollower
    /// The menu bar's Usage menu; created once the models exist.
    private(set) var usageMenu: CmuxUsageMenu?
    /// Every window's Trace adapter, held weakly: a closed window's adapter goes with its window.
    private let adapters = NSHashTable<CmuxTraceWindowAdapter>.weakObjects()

    /// Makes a window's Trace state reachable from app-wide code (shortcuts, socket commands).
    func register(_ adapter: CmuxTraceWindowAdapter) {
        adapters.add(adapter)
    }

    /// The adapters of the windows still open.
    var windowAdapters: [CmuxTraceWindowAdapter] {
        adapters.allObjects
    }

    /// The Trace adapter of an AppKit window, nil when the window is not a cmux main window.
    func adapter(forWindowNumber windowNumber: Int) -> CmuxTraceWindowAdapter? {
        guard let context = AppDelegate.shared?.mainWindowContexts.values.first(where: { $0.window?.windowNumber == windowNumber }) else { return nil }
        return windowAdapters.first { $0.tabManager === context.tabManager }
    }

    /// Opens the daily budget sheet in the window the person is in, else in any open window.
    func openDailyBudgetSheet() {
        let adapter = NSApp.keyWindow.flatMap { adapter(forWindowNumber: $0.windowNumber) }
            ?? NSApp.mainWindow.flatMap { adapter(forWindowNumber: $0.windowNumber) }
            ?? windowAdapters.first
        adapter?.sidebar.sheet = .dailyBudget
    }

    private init() {
        Self.isCreated = true
        // Links open in the person's default browser, where their passwords are, unless they turn
        // cmux's built-in browser back on in Settings.
        // `ApplePressAndHoldEnabled` is left to macOS: holding a letter in a text field opens the
        // accent menu as in other apps. macOS reads that key once per process,
        // so it cannot follow focus; the terminal keeps its key repeat by itself
        // (`GhosttyNSView.readsKeyRepeatWithoutInputMethods`).
        UserDefaults.standard.register(defaults: [
            BrowserLinkOpenSettings.openTerminalLinksInCmuxBrowserKey: false,
            BrowserLinkOpenSettings.openSidebarPullRequestLinksInCmuxBrowserKey: false,
            BrowserLinkOpenSettings.openSidebarPortLinksInCmuxBrowserKey: false,
            BrowserLinkOpenSettings.interceptTerminalOpenCommandInCmuxBrowserKey: false,
        ])
        CmuxLinkOpenDefaults.storeIfNoneStored()
        let environment = ProcessInfo.processInfo.environment
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        // An isolated native run keeps caches and workflows outside the live app's files.
        let isolatedData = environment["CMUX_TRACE_STORAGE_DIR"].flatMap { path in
            path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true) : nil
        }
        let support = isolatedData ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("cmux-trace", isDirectory: true)
        let configuration = SessionIndexConfiguration.standard(
            environment: environment,
            homeDirectory: home,
            timeZone: .current,
            cacheURL: support.appendingPathComponent("session-index.plist")
        )
        let sharedData = environment["CLAUDE_TRACE_DATA_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".claude-trace", isDirectory: true)
        let watchedFolders = configuration.claudeHomes.map { $0.appendingPathComponent("projects", isDirectory: true) }
            + [configuration.codexHome].compactMap { $0 }

        sessions = TraceSessionsModel(
            index: SessionIndex(configuration: configuration),
            pinStore: SessionPinStore(fileURL: sharedData.appendingPathComponent("session-pins.json")),
            nameStore: SessionNameStore(fileURL: sharedData.appendingPathComponent("session-names.json")),
            placementDirectory: AgentHookSessionDirectory(
                stateDirectory: AgentHookSessionDirectory.stateDirectory(environment: environment, homeDirectory: home)
            ),
            watcher: TranscriptChangeWatcher(folders: watchedFolders),
            rateCardFeed: RateCardFeed(storeURL: support.appendingPathComponent("price-changes.json")),
            timeZone: .current
        )
        settings = TraceSettings(defaults: .standard)

        // Workflows keep their own folder, apart from the VS Code extension's, so both can run.
        let workflowData = isolatedData?.appendingPathComponent("workflows", isDirectory: true)
            ?? home.appendingPathComponent(".cmux-trace", isDirectory: true)
        let runStore = WorkflowRunStore(folder: workflowData.appendingPathComponent("runs", isDirectory: true))
        let shellEnvironment = LoginShellEnvironment(shellPath: environment["SHELL"] ?? "/bin/zsh", fallback: environment)
        workflowSessions = CmuxWorkflowSessionRunner(
            claudeHome: configuration.claudeHomes.first ?? home.appendingPathComponent(".claude", isDirectory: true),
            codexHome: configuration.codexHome ?? home.appendingPathComponent(".codex", isDirectory: true),
            promptFolder: support.appendingPathComponent("prompts", isDirectory: true),
            runStore: runStore,
            shellEnvironment: shellEnvironment
        )
        let engine = WorkflowEngine(
            sessionRunner: workflowSessions,
            stepRunner: LoginShellStepRunner(environment: shellEnvironment),
            runStore: runStore
        )
        workflows = TraceWorkflowsModel(
            store: WorkflowStore(folder: workflowData.appendingPathComponent("workflows", isDirectory: true)),
            runStore: runStore,
            engine: engine,
            defaults: .standard
        )
        tabTitles = CmuxTabTitleFollower(sessions: sessions)
        sessions.start()
        workflows.start()
        tabTitles.start()
        usageMenu = CmuxUsageMenu(sessions: sessions, settings: settings)
        usageMenu?.start()

        let sessions = self.sessions
        let workflows = self.workflows
        Task { @MainActor in
            for await _ in NotificationCenter.default.notifications(named: NSApplication.willTerminateNotification) {
                sessions.stop()
                workflows.stop()
            }
        }
    }
}
