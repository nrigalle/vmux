/// The CLI, model, effort and permission mode a session runs with: a step's inline Claude settings, an
/// agent's, or the judge's.
struct SessionSettings: Sendable, Hashable {
    let provider: SessionProvider
    let model: ModelChoice
    let effort: EffortLevel
    let permissionMode: ClaudePermissionMode

    /// A step's inline settings, always Claude.
    static func claude(model: ModelChoice, effort: EffortLevel, permissionMode: ClaudePermissionMode) -> SessionSettings {
        SessionSettings(provider: .claude, model: model, effort: effort, permissionMode: permissionMode)
    }

    /// An agent's settings; an agent without a permission mode takes `defaultMode`.
    static func agent(_ agent: WorkflowAgent, defaultMode: ClaudePermissionMode) -> SessionSettings {
        SessionSettings(provider: agent.provider, model: agent.model, effort: agent.effort, permissionMode: agent.permissionMode ?? defaultMode)
    }
}
