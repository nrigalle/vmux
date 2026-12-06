/// A named agent of a workflow: one Claude Code or Codex conversation that every step using it
/// continues, instead of starting a session of its own.
public struct WorkflowAgent: Sendable, Hashable {
    /// Agent id, unique in the workflow; the same rules as block ids.
    public var id: String
    /// Display name, also the title of its sessions.
    public var name: String
    /// The CLI that runs it.
    public var provider: SessionProvider
    /// A model id of that provider, or the account default.
    public var model: ModelChoice
    /// Reasoning effort, one the provider supports (see ``EffortLevel/isSupported(by:)``).
    public var effort: EffortLevel
    /// Permission mode of its sessions; nil uses the engine's, bypass by default.
    public var permissionMode: ClaudePermissionMode?

    /// Creates an agent.
    /// - Parameters:
    ///   - id: Agent id.
    ///   - name: Display name.
    ///   - provider: Claude Code or Codex.
    ///   - model: Model.
    ///   - effort: Effort.
    ///   - permissionMode: Permission mode, nil for the engine's.
    public init(
        id: String,
        name: String,
        provider: SessionProvider,
        model: ModelChoice,
        effort: EffortLevel,
        permissionMode: ClaudePermissionMode? = nil
    ) {
        self.id = id
        self.name = name
        self.provider = provider
        self.model = model
        self.effort = effort
        self.permissionMode = permissionMode
    }
}
