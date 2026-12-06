import CmuxTrace
import CmuxWorkspaces
import Foundation

/// Runs workflow sessions as cmux terminals: each run gets a workspace in its folder, opened in the
/// active window, and each session a terminal in it, started the way a New session starts its agent.
///
/// Prompts go through a private file the shell reads when the agent starts, so a long prompt or a
/// judge's conversation digest never has to be typed. A run's workspace closes when its sessions end,
/// unless it is the window's last one.
@MainActor
final class CmuxWorkflowSessionRunner: WorkflowSessionRunner {
    /// A run's workspace and the terminals still open in it.
    private struct RunWorkspace {
        weak var tabManager: TabManager?
        let workspaceID: UUID
        var panels: Set<UUID>
    }

    private let claudeProjects: URL
    private let codexSessions: URL
    private let promptFolder: URL
    private let runStore: WorkflowRunStore
    private let shellEnvironment: LoginShellEnvironment
    private let launcher = CmuxTraceTerminalLauncher()
    /// Open runs; windows hear when a run's workspace opens or closes, not when its terminals change.
    private var runs: [String: RunWorkspace] = [:] {
        didSet {
            guard Set(oldValue.keys) != Set(runs.keys) else { return }
            NotificationCenter.default.post(name: .cmuxTraceRunWorkspacesChanged, object: self)
        }
    }

    /// Creates the runner.
    /// - Parameters:
    ///   - claudeHome: Claude's configuration folder, whose `projects` folder holds transcripts.
    ///   - codexHome: Codex's home, whose `sessions` folder holds rollouts.
    ///   - promptFolder: Private folder for prompt files.
    ///   - runStore: The runs, read for a run's name when its workspace opens.
    ///   - shellEnvironment: The person's login-shell environment, which finds `codex`.
    init(claudeHome: URL, codexHome: URL, promptFolder: URL, runStore: WorkflowRunStore, shellEnvironment: LoginShellEnvironment) {
        claudeProjects = claudeHome.appendingPathComponent("projects", isDirectory: true)
        codexSessions = codexHome.appendingPathComponent("sessions", isDirectory: true)
        self.promptFolder = promptFolder
        self.runStore = runStore
        self.shellEnvironment = shellEnvironment
    }

    /// Opens the session's terminal in the run's workspace once its ids are settled, so a Codex
    /// session that cannot be created leaves no empty workspace or terminal behind.
    func start(_ request: WorkflowSessionRequest) async throws -> any WorkflowSession {
        let plan = switch request.provider {
        case .claude: CmuxWorkflowSessionPlan.claude(request, claudeProjects: claudeProjects)
        case .codex: try await CmuxWorkflowSessionPlan.codex(request, codexSessions: codexSessions, shellEnvironment: shellEnvironment)
        }
        guard let (tabManager, workspace) = await workspace(for: request) else {
            throw WorkflowSessionError(reason: String(localized: "trace.workflow.noWindow", defaultValue: "No cmux window is open to run this step in."))
        }
        let promptFile = request.prompt.isEmpty ? nil : try writePrompt(request.prompt)
        let launch = AgentLaunch(
            provider: request.provider,
            arguments: plan.arguments,
            workingDirectory: request.workingDirectory,
            title: request.title,
            sessionID: SessionID(provider: request.provider, nativeID: plan.sessionID)
        )
        guard let panelID = launcher.open(launch, in: workspace, focus: false, promptFile: promptFile?.path) else {
            if let promptFile { try? FileManager.default.removeItem(at: promptFile) }
            throw WorkflowSessionError(reason: String(localized: "trace.workflow.noTerminal", defaultValue: "cmux could not open a terminal for this step."))
        }
        runs[request.runID]?.panels.insert(panelID)
        let runID = request.runID
        return CmuxWorkflowSession(
            sessionID: plan.sessionID,
            transcriptPath: plan.transcriptPath,
            source: plan.source,
            agentKey: request.provider == .claude ? "claude_code" : "codex",
            tabManager: tabManager,
            workspaceID: workspace.id,
            panelID: panelID,
            promptFile: promptFile
        ) { [weak self] in
            self?.runs[runID]?.panels.remove(panelID)
        }
    }

    /// Starts the orchestrator on the step's conversation tail and reads its one-line verdict. The
    /// engine picks its agent, model and effort; the orchestrator plans only: it reads, it never edits.
    func judge(goal: String, transcriptPath: String, request: WorkflowSessionRequest) async -> WorkflowJudgement {
        let digest = ConversationDigest().digest(ofTranscriptAt: transcriptPath)
        let judgeRequest = WorkflowSessionRequest(
            runID: request.runID,
            blockID: request.blockID,
            workingDirectory: request.workingDirectory,
            provider: request.provider,
            prompt: OrchestratorPrompt().prompt(taskGoal: goal, conversationTail: digest),
            model: request.model,
            effort: request.effort,
            permissionMode: .plan,
            resumeSessionID: nil,
            title: request.title
        )
        let started = Date()
        let session: any WorkflowSession
        do {
            session = try await start(judgeRequest)
        } catch {
            let reason = (error as? WorkflowSessionError)?.reason ?? error.localizedDescription
            return WorkflowJudgement(decision: .needsInput(reason: reason), sessionID: nil)
        }
        let end = await session.waitForTurnEnd(since: started)
        let reply = await session.lastAssistantText()
        await session.dispose()
        guard end == .stopped else {
            let reason = String(localized: "trace.workflow.orchestratorSilent", defaultValue: "The orchestrator could not answer. Review the step yourself.")
            return WorkflowJudgement(decision: .needsInput(reason: reason), sessionID: session.sessionID)
        }
        return WorkflowJudgement(decision: OrchestratorDecision(parsing: reply), sessionID: session.sessionID)
    }

    /// Closes the run's terminals, then its workspace; the window's last workspace stays as its
    /// hidden stand-in instead.
    func endSessions(ofRun runID: String) async {
        guard let run = runs.removeValue(forKey: runID), let tabManager = run.tabManager,
              let workspace = tabManager.tabs.first(where: { $0.id == run.workspaceID }) else { return }
        for panel in run.panels where workspace.panels[panel] != nil {
            _ = workspace.closePanel(panel, force: true)
        }
        guard workspace.panels.isEmpty else { return }
        if tabManager.tabs.count > 1 {
            tabManager.closeWorkspace(workspace, recordHistory: false)
        } else {
            _ = workspace.setCustomTitle(nil)
        }
    }

    /// Workspaces of runs whose workspace is still open, by run id.
    var openRunWorkspaces: [String: UUID] {
        runs.compactMapValues { run in
            run.tabManager?.tabs.contains { $0.id == run.workspaceID } == true ? run.workspaceID : nil
        }
    }

    /// The run a workspace was opened for, nil for any other workspace.
    func runID(ofWorkspace workspaceID: UUID) -> String? {
        runs.first { $0.value.workspaceID == workspaceID }?.key
    }

    /// The run's workspace, opened empty in the active window the first time the run needs one.
    private func workspace(for request: WorkflowSessionRequest) async -> (TabManager, Workspace)? {
        if let run = runs[request.runID], let tabManager = run.tabManager,
           let workspace = tabManager.tabs.first(where: { $0.id == run.workspaceID }) {
            return (tabManager, workspace)
        }
        let name = await runStore.run(id: request.runID)?.name
        guard let tabManager = AppDelegate.shared?.tabManager,
              let workspace = tabManager.addWorkspaceIfActive(
                title: name ?? String(localized: "trace.workflow.runWorkspace", defaultValue: "Workflow run"),
                titleSource: .user,
                workingDirectory: request.workingDirectory,
                initialSurface: .empty,
                inheritWorkingDirectory: false,
                select: false,
                autoWelcomeIfNeeded: false
              ) else { return nil }
        runs[request.runID] = RunWorkspace(tabManager: tabManager, workspaceID: workspace.id, panels: [])
        return (tabManager, workspace)
    }

    /// Writes a prompt to a file only this user can read.
    private func writePrompt(_ prompt: String) throws -> URL {
        try FileManager.default.createDirectory(at: promptFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = promptFolder.appendingPathComponent("\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: file.path, contents: Data(prompt.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw WorkflowSessionError(reason: String(localized: "trace.workflow.promptNotWritten", defaultValue: "The step's prompt could not be written for its agent."))
        }
        return file
    }
}

extension Notification.Name {
    /// Posted by the workflow session runner when a run's workspace opens or closes.
    static let cmuxTraceRunWorkspacesChanged = Notification.Name("cmuxTrace.runWorkspacesChanged")
}
