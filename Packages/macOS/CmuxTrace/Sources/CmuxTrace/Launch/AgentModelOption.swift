/// A model a new session can start on, with the name shown in pickers.
public struct AgentModelOption: Identifiable, Sendable, Hashable {
    /// Model id passed to the CLI, nil for the account's default model.
    public let modelID: String?
    /// Name shown in pickers, nil for the account default (the UI labels it).
    public let displayName: String?
    /// Reasoning efforts the model accepts, besides the CLI default.
    public let efforts: [String]

    public var id: String { modelID ?? "" }

    /// Creates an option.
    public init(modelID: String?, displayName: String?, efforts: [String]) {
        self.modelID = modelID
        self.displayName = displayName
        self.efforts = efforts
    }

    /// Claude models offered for new sessions, newest line first. Claude Code has no model list
    /// command outside a session, so this matrix is kept by hand.
    public static let claudeModels: [AgentModelOption] = [
        AgentModelOption(modelID: nil, displayName: nil, efforts: claudeEfforts),
        AgentModelOption(modelID: "claude-opus-5-5", displayName: "Opus 5.5", efforts: claudeEfforts),
        AgentModelOption(modelID: "claude-fable-5-1", displayName: "Fable 5.1", efforts: claudeEfforts),
        AgentModelOption(modelID: "claude-sonnet-5", displayName: "Sonnet 5", efforts: claudeEfforts),
        AgentModelOption(modelID: "claude-opus-5", displayName: "Opus 5", efforts: claudeEfforts),
        AgentModelOption(modelID: "claude-haiku-4-5", displayName: "Haiku 4.5", efforts: []),
    ]

    /// Codex choices: the account default first, then the models `codex debug models` lists.
    ///
    /// The account default accepts the efforts of the model the Codex config selects, or, when
    /// that model is unknown, the efforts every listed model accepts.
    /// - Parameters:
    ///   - listed: Listed models in the CLI's order.
    ///   - defaultModelID: The model `~/.codex/config.toml` selects, nil when unset.
    public static func codexChoices(listed: [AgentModelOption], defaultModelID: String?) -> [AgentModelOption] {
        let defaultEfforts = listed.first { $0.modelID == defaultModelID }?.efforts
            ?? listed.first.map { first in
                first.efforts.filter { effort in listed.allSatisfy { $0.efforts.contains(effort) } }
            }
            ?? []
        return [AgentModelOption(modelID: nil, displayName: nil, efforts: defaultEfforts)] + listed
    }

    private static let claudeEfforts = ["low", "medium", "high", "xhigh", "max"]
}
