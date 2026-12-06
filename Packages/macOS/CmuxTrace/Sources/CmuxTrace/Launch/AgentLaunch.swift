/// An agent CLI invocation for the app to start in a terminal.
///
/// Arguments exclude the executable: the app renders it (cmux routes agents through wrappers that
/// install its hooks), then quotes the arguments with ``ShellQuoter``.
public struct AgentLaunch: Sendable, Hashable {
    /// Which CLI to run.
    public let provider: SessionProvider
    /// Arguments after the executable, unquoted.
    public let arguments: [String]
    /// Folder to start in, nil for the app's default.
    public let workingDirectory: String?
    /// Name of the session, shown on its terminal; nil to let the agent title it.
    public let title: String?
    /// The session this launch runs, when known before it starts: resumed sessions and Claude
    /// sessions given `--session-id`. Nil when the CLI picks the id.
    public let sessionID: SessionID?

    /// Creates a launch.
    public init(provider: SessionProvider, arguments: [String], workingDirectory: String?, title: String?, sessionID: SessionID? = nil) {
        self.provider = provider
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.title = title
        self.sessionID = sessionID
    }

    /// Resumes a session from the history, in the folder it ran in, on the model it last used.
    /// - Parameters:
    ///   - session: The session to resume.
    ///   - title: Name shown on its terminal, nil to let the agent title it.
    ///   - permissionMode: Permissions of the resumed session.
    public init(resuming session: SessionSummary, title: String?, permissionMode: ClaudePermissionMode) {
        switch session.id.provider {
        case .claude:
            var arguments = ["--resume", session.id.nativeID]
            if let model = session.model, model.hasPrefix("claude-") {
                arguments += ["--model", model]
            }
            self.init(
                provider: .claude,
                arguments: arguments + permissionMode.claudeArguments,
                workingDirectory: session.cwd,
                title: title,
                sessionID: session.id
            )
        case .codex:
            self.init(
                provider: .codex,
                arguments: ["resume", session.id.nativeID] + Self.codexStartupOverrides + permissionMode.codexArguments,
                workingDirectory: session.cwd,
                title: title,
                sessionID: session.id
            )
        }
    }

    /// Codex options on every launch: no update check at startup, whose prompt would hold the
    /// session and, after an update, keep the shell alive once Codex ends.
    public static let codexStartupOverrides = ["-c", "check_for_update_on_startup=false"]
}
