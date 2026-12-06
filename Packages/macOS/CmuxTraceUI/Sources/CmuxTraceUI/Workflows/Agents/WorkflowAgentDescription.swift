import CmuxTrace

/// How an agent reads in lists and step inspectors: `Claude · Opus 5.5`.
struct WorkflowAgentDescription {
    let agent: WorkflowAgent
    /// Codex models as the installed CLI lists them, for their display names.
    let codexModels: [AgentModelOption]

    /// Provider and model.
    var providerAndModel: String {
        "\(agent.provider.displayName) · \(modelName)"
    }

    /// The model's display name, `Default` for the account's default.
    var modelName: String {
        guard !agent.model.isAccountDefault else {
            return String(localized: "trace.agent.defaultModel", defaultValue: "Default", bundle: .module)
        }
        let options = agent.provider == .claude ? AgentModelOption.claudeModels : codexModels
        return options.first { $0.modelID == agent.model.rawValue }?.displayName ?? agent.model.rawValue
    }
}
