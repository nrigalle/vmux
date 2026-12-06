/// The Claude model a workflow step runs on: a model id passed to `claude --model`, or the account default.
///
/// Any non-empty id is accepted, so a workflow saved with a model this app does not list yet (or no
/// longer lists) still opens and runs. ``curated`` is only what pickers offer.
public struct ModelChoice: Sendable, Hashable, RawRepresentable {
    /// The stored value: `default` or a model id such as `claude-opus-5-5`.
    public let rawValue: String

    /// Creates a choice; nil for an empty string.
    /// - Parameter rawValue: `default` or a model id.
    public init?(rawValue: String) {
        guard !rawValue.isEmpty else { return nil }
        self.rawValue = rawValue
    }

    private init(known rawValue: String) {
        self.rawValue = rawValue
    }

    /// No `--model` flag: the account's default model.
    public static let accountDefault = ModelChoice(known: "default")
    /// The model new steps start with.
    public static let appDefault = ModelChoice(known: "claude-opus-5-5")
    /// The model that judges each step.
    public static let judge = ModelChoice(known: "claude-sonnet-5")

    /// Models offered in pickers, in display order.
    public static let curated: [ModelChoice] = [
        .accountDefault,
        .appDefault,
        ModelChoice(known: "claude-fable-5-1"),
        ModelChoice(known: "claude-sonnet-5-5"),
        ModelChoice(known: "claude-sonnet-5"),
        ModelChoice(known: "claude-opus-5"),
        ModelChoice(known: "claude-fable-5"),
        ModelChoice(known: "claude-haiku-4-5"),
    ]

    /// Whether the step uses the account default.
    public var isAccountDefault: Bool { rawValue == "default" }

    /// The value for `claude --model`, or nil to omit the flag.
    public var modelArgument: String? { isAccountDefault ? nil : rawValue }
}
