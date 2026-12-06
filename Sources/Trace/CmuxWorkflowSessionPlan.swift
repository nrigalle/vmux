import CmuxTrace
import Foundation

/// What a workflow session opens with: its id, the agent's command-line arguments, and the
/// transcript its turns are read from.
///
/// Both ids are known before the terminal opens, so the engine can always resume the session:
/// Claude takes the id it is given (`--session-id`); Codex creates the session through its app
/// server first, and the terminal opens it with `codex resume`.
struct CmuxWorkflowSessionPlan {
    /// The agent's session id.
    let sessionID: String
    /// Arguments after the agent's executable; the prompt is added by the launcher.
    let arguments: [String]
    /// The transcript, empty when Codex has not written it yet.
    let transcriptPath: String
    /// Reads the session's turns.
    let source: any WorkflowTurnSource

    /// A Claude Code session: a new one named after the step, or `--resume`.
    /// - Parameters:
    ///   - request: What the engine asks for.
    ///   - claudeProjects: Claude's `projects` folder, where the transcript is written.
    static func claude(_ request: WorkflowSessionRequest, claudeProjects: URL) -> CmuxWorkflowSessionPlan {
        let sessionID = request.resumeSessionID ?? UUID().uuidString.lowercased()
        var arguments = request.resumeSessionID == nil ? ["--session-id", sessionID, "--name=\(request.title)"] : ["--resume", sessionID]
        if let model = request.model.modelArgument { arguments += ["--model", model] }
        arguments += ["--effort", request.effort.rawValue] + request.permissionMode.claudeArguments
        let transcript = claudeProjects
            .appendingPathComponent(ClaudeProjectFolder(workingDirectory: request.workingDirectory).name, isDirectory: true)
            .appendingPathComponent("\(sessionID).jsonl")
            .path
        return CmuxWorkflowSessionPlan(
            sessionID: sessionID,
            arguments: arguments,
            transcriptPath: transcript,
            source: WorkflowTranscriptFollower(path: transcript, skipsExistingLines: request.resumeSessionID != nil)
        )
    }

    /// A Codex session: created named through Codex's app server, or the one to resume; either way
    /// opened with `codex resume <id>`, the model, effort and permissions passed again because a
    /// resumed Codex session takes them from its command line.
    /// - Parameters:
    ///   - request: What the engine asks for.
    ///   - codexSessions: Codex's `sessions` folder, where rollouts are written.
    ///   - shellEnvironment: The person's login-shell environment, which finds `codex`.
    /// - Throws: ``WorkflowSessionError`` when Codex is missing or does not create the session.
    static func codex(_ request: WorkflowSessionRequest, codexSessions: URL, shellEnvironment: LoginShellEnvironment) async throws -> CmuxWorkflowSessionPlan {
        let model = request.model.modelArgument
        let effort = request.effort.rawValue
        let sessionID: String
        var rolloutPath: String?
        if let resumed = request.resumeSessionID {
            sessionID = resumed
        } else {
            guard let codex = await shellEnvironment.executable(named: "codex") else {
                throw WorkflowSessionError(reason: String(localized: "trace.workflow.codexMissing", defaultValue: "Codex was not found on your shell's PATH. Install it or pick a Claude agent."))
            }
            let starter = CodexThreadStarter(executable: codex, environment: await shellEnvironment.variables())
            do {
                let thread = try await starter.start(CodexThreadStarter.Options(
                    workingDirectory: request.workingDirectory,
                    model: model,
                    effort: effort,
                    permissionMode: request.permissionMode,
                    name: request.title
                ))
                sessionID = thread.id
                rolloutPath = thread.rolloutPath
            } catch let failure as CodexThreadStarter.Failure {
                throw WorkflowSessionError(reason: reason(failure))
            }
        }
        let follower = CodexRolloutFollower(
            sessionID: sessionID,
            sessionsFolder: codexSessions,
            rolloutPath: rolloutPath,
            skipsExistingLines: request.resumeSessionID != nil
        )
        var arguments = ["resume", sessionID] + AgentLaunch.codexStartupOverrides
        if let model { arguments += ["-m", model] }
        arguments += ["-c", "model_reasoning_effort=\"\(effort)\""] + request.permissionMode.codexArguments
        return CmuxWorkflowSessionPlan(
            sessionID: sessionID,
            arguments: arguments,
            transcriptPath: await follower.locateRollout() ?? "",
            source: follower
        )
    }

    /// Why Codex could not create a step's session, for the person.
    private static func reason(_ failure: CodexThreadStarter.Failure) -> String {
        switch failure {
        case let .launchFailed(detail):
            return String.localizedStringWithFormat(
                String(localized: "trace.workflow.codexLaunchFailed", defaultValue: "Codex could not be started: %@"),
                detail
            )
        case let .refused(message):
            return String.localizedStringWithFormat(
                String(localized: "trace.workflow.codexRefused", defaultValue: "Codex refused to open this step's session: %@"),
                message
            )
        case .invalidSession:
            return String(localized: "trace.workflow.codexInvalidSession", defaultValue: "Codex did not return a session for this step.")
        case .closed:
            return String(localized: "trace.workflow.codexClosed", defaultValue: "Codex stopped before this step's session was saved.")
        case .timedOut:
            return String(localized: "trace.workflow.codexTimedOut", defaultValue: "Codex took too long to open this step's session.")
        }
    }
}
