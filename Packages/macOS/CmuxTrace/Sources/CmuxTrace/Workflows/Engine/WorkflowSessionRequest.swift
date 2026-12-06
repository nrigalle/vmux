/// One interactive agent session the engine needs: where it runs, what it is asked, on which CLI and model.
public struct WorkflowSessionRequest: Sendable, Hashable {
    /// Run the session belongs to.
    public let runID: String
    /// Block the session serves, used for its terminal title.
    public let blockID: String
    /// Folder the session starts in: the run's pinned working folder.
    public let workingDirectory: String
    /// The CLI that runs the session: Claude Code, or Codex for a Codex agent.
    public let provider: SessionProvider
    /// First prompt, passed on the command line; empty for a bare resume.
    public let prompt: String
    /// Model the session runs on, one of the provider's or the account default.
    public let model: ModelChoice
    /// Reasoning effort.
    public let effort: EffortLevel
    /// Permission mode; prompts it raises surface as a step waiting on the person.
    public let permissionMode: ClaudePermissionMode
    /// Session to continue with `--resume`, nil to start a new one.
    public let resumeSessionID: String?
    /// Short label for the terminal.
    public let title: String

    /// Creates a request.
    public init(
        runID: String,
        blockID: String,
        workingDirectory: String,
        provider: SessionProvider,
        prompt: String,
        model: ModelChoice,
        effort: EffortLevel,
        permissionMode: ClaudePermissionMode,
        resumeSessionID: String?,
        title: String
    ) {
        self.runID = runID
        self.blockID = blockID
        self.workingDirectory = workingDirectory
        self.provider = provider
        self.prompt = prompt
        self.model = model
        self.effort = effort
        self.permissionMode = permissionMode
        self.resumeSessionID = resumeSessionID
        self.title = title
    }
}
