import CmuxTrace
import Foundation

/// A workflow step's Claude Code or Codex session running in a cmux terminal.
///
/// A turn ends when the agent's transcript records its end; the agent needs the person when cmux's
/// hooks report a question or permission prompt that was not already pending when the wait began;
/// the terminal closing ends the session. Messages reach the agent as a person sends them: pasted
/// into its terminal, then Enter.
@MainActor
final class CmuxWorkflowSession: WorkflowSession {
    /// How often a waiting step looks at the transcript and the terminal.
    private static let pollInterval: Duration = .milliseconds(750)

    nonisolated let sessionID: String
    nonisolated let transcriptPath: String

    private weak var tabManager: TabManager?
    private let workspaceID: UUID
    private let panelID: UUID
    private let agentKey: String
    private let promptFile: URL?
    private let source: any WorkflowTurnSource
    private let onDispose: () -> Void
    private var isDisposed = false

    /// Creates the handle of a session just typed into its terminal.
    /// - Parameters:
    ///   - sessionID: The agent's session id.
    ///   - transcriptPath: Where the agent writes the session, empty when not known.
    ///   - source: Reads the session's turns from that transcript.
    ///   - agentKey: cmux's hook key for the agent, which reports it waiting on the person.
    ///   - tabManager: The window holding the run's workspace.
    ///   - workspaceID: The run's workspace.
    ///   - panelID: The session's terminal.
    ///   - promptFile: The first prompt's file, deleted with the session.
    ///   - onDispose: Tells the runner the terminal is gone.
    init(
        sessionID: String,
        transcriptPath: String,
        source: any WorkflowTurnSource,
        agentKey: String,
        tabManager: TabManager,
        workspaceID: UUID,
        panelID: UUID,
        promptFile: URL?,
        onDispose: @escaping () -> Void
    ) {
        self.sessionID = sessionID
        self.transcriptPath = transcriptPath
        self.source = source
        self.agentKey = agentKey
        self.tabManager = tabManager
        self.workspaceID = workspaceID
        self.panelID = panelID
        self.promptFile = promptFile
        self.onDispose = onDispose
    }

    func waitForTurnEnd(since: Date) async -> WorkflowTurnEnd {
        let sinceMs = since.timeIntervalSince1970 * 1_000
        var wasWaitingOnPerson = isWaitingOnPerson
        while !Task.isCancelled {
            guard workspace?.panels[panelID] != nil else { return .terminalClosed }
            if await source.turnEnded(since: sinceMs) { return .stopped }
            let isWaiting = isWaitingOnPerson
            if isWaiting, !wasWaitingOnPerson { return .needsInput }
            wasWaitingOnPerson = isWaiting
            do {
                try await Task.sleep(for: Self.pollInterval)
            } catch {
                break
            }
        }
        return .aborted
    }

    func lastAssistantText() async -> String {
        await source.lastAssistantText
    }

    /// Pastes `text` into the agent's terminal and presses Enter, returning once the agent recorded it.
    /// - Throws: ``WorkflowSessionError`` when the terminal is gone or the agent never received it.
    func send(_ text: String) async throws {
        do {
            try await WorkflowMessageDelivery().deliver(
                text,
                paste: { [weak self] text in self?.terminal?.sendText(text) ?? false },
                pressEnter: { [weak self] in self?.terminal?.sendNamedKey("enter") ?? false },
                source: source
            )
        } catch WorkflowMessageDelivery.Failure.terminalClosed {
            throw WorkflowSessionError(reason: String(localized: "trace.workflow.messageTerminalClosed", defaultValue: "The agent's terminal was closed before the message was sent."))
        } catch WorkflowMessageDelivery.Failure.notReceived {
            throw WorkflowSessionError(reason: String(localized: "trace.workflow.messageNotReceived", defaultValue: "The agent did not receive the message. Check its terminal."))
        }
    }

    func reveal() async {
        guard let tabManager else { return }
        NotificationCenter.default.post(
            name: .cmuxTraceRevealTerminal,
            object: tabManager,
            userInfo: [CmuxTraceTerminalTarget.userInfoKey: CmuxTraceTerminalTarget(workspaceID: workspaceID, panelID: panelID)]
        )
    }

    func dispose() async {
        guard !isDisposed else { return }
        isDisposed = true
        if let workspace, workspace.panels[panelID] != nil {
            _ = workspace.closePanel(panelID, force: true)
        }
        if let promptFile { try? FileManager.default.removeItem(at: promptFile) }
        onDispose()
    }

    private var workspace: Workspace? {
        tabManager?.tabs.first { $0.id == workspaceID }
    }

    private var terminal: TerminalPanel? {
        workspace?.terminalPanel(for: panelID)
    }

    /// Whether cmux's hooks say the agent waits on a question or a permission prompt.
    private var isWaitingOnPerson: Bool {
        workspace?.agentLifecycleStatesByPanelId[panelID]?[agentKey] == .needsInput
    }
}
