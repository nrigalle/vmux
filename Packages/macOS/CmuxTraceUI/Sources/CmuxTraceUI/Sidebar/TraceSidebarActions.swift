public import CmuxTrace
public import Foundation

/// What the sidebar asks the app to do; the app implements each with its own window and terminal APIs.
public struct TraceSidebarActions {
    /// Selects a workspace, as clicking its row in the classic sidebar does.
    public var selectWorkspace: @MainActor (UUID) -> Void
    /// Shows a workspace and focuses one of its terminal panels, or its focused panel when nil.
    public var focusTerminal: @MainActor (_ workspaceID: UUID, _ panelID: UUID?) -> Void
    /// Adds a workspace for a folder, empty until sessions are added to it.
    public var addWorkspace: @MainActor (_ name: String, _ folder: String) -> Void
    /// Closes a workspace and its sessions, asking first when something still runs.
    public var closeWorkspace: @MainActor (UUID) -> Void
    /// Starts the request's sessions as terminals of a workspace.
    public var startSessions: @MainActor (_ request: NewSessionRequest, _ workspaceID: UUID) -> Void
    /// The Codex models the installed CLI offers, account default first.
    public var codexModels: @MainActor () async -> [AgentModelOption]
    /// Resumes a session from the history in the workspace of its folder.
    public var resumeSession: @MainActor (SessionSummary) -> Void
    /// Switches this window back to cmux's classic sidebar.
    public var useClassicSidebar: @MainActor () -> Void
    /// The agents running in a workspace's terminals at this moment, in the terminals' order,
    /// found from each terminal's processes: the sessions a link can join.
    public var runningAgents: @MainActor (_ workspaceID: UUID) -> [TraceAgentPanel]
    /// Names a workspace; an empty name returns it to its automatic name.
    public var renameWorkspace: @MainActor (_ workspaceID: UUID, _ name: String) -> Void
    /// Starts a VAS in a workspace: the app creates the CEO and the CTO as new sessions, each in
    /// its own pane and started without asking, each with its introduction and the brief on its
    /// command line, then the team that holds both seats. Answers once that is done, or why
    /// nothing usable started, in one sentence for the person.
    public var startVAS: @MainActor (_ workspaceID: UUID, _ brief: String, _ hirePermissions: SessionLinkHirePermissions) async -> HubStartResult
    /// The seats a VAS starts with, as the start window shows them: the ones the app creates.
    public var vasSeats: [HubVASSeat]

    /// Creates the action set.
    public init(
        selectWorkspace: @escaping @MainActor (UUID) -> Void,
        focusTerminal: @escaping @MainActor (UUID, UUID?) -> Void,
        addWorkspace: @escaping @MainActor (String, String) -> Void,
        closeWorkspace: @escaping @MainActor (UUID) -> Void,
        startSessions: @escaping @MainActor (NewSessionRequest, UUID) -> Void,
        codexModels: @escaping @MainActor () async -> [AgentModelOption],
        resumeSession: @escaping @MainActor (SessionSummary) -> Void,
        useClassicSidebar: @escaping @MainActor () -> Void,
        runningAgents: @escaping @MainActor (UUID) -> [TraceAgentPanel] = { _ in [] },
        renameWorkspace: @escaping @MainActor (UUID, String) -> Void = { _, _ in },
        startVAS: (@MainActor (UUID, String, SessionLinkHirePermissions) async -> HubStartResult)? = nil,
        vasSeats: [HubVASSeat] = HubVASSeat.standard
    ) {
        self.selectWorkspace = selectWorkspace
        self.focusTerminal = focusTerminal
        self.addWorkspace = addWorkspace
        self.closeWorkspace = closeWorkspace
        self.startSessions = startSessions
        self.codexModels = codexModels
        self.resumeSession = resumeSession
        self.useClassicSidebar = useClassicSidebar
        self.runningAgents = runningAgents
        self.renameWorkspace = renameWorkspace
        // An app that cannot start a team says so in the window, in a sentence.
        self.startVAS = startVAS ?? { _, _, _ in
            .failed(String(localized: "trace.hub.vas.unavailable", defaultValue: "This build cannot start a team.", bundle: .module))
        }
        self.vasSeats = vasSeats
    }
}
