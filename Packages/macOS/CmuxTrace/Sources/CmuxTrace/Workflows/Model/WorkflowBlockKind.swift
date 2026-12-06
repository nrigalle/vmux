/// The kind of a workflow block, the `kind` discriminator in workflow files.
public enum WorkflowBlockKind: String, Sendable, Hashable, CaseIterable {
    case worker
    case parallel
    case loop
    case script
    case http
    case file
    case condition
    case wait
    case reduce
    case llm
    case evaluator
    case map
    case pool
    case approval
    case input
    /// Sends a message to a workflow agent.
    case message

    /// Whether the kind runs without a Claude session (a `reduce` in llm mode still starts one).
    public var isDeterministic: Bool {
        switch self {
        case .script, .http, .file, .condition, .wait, .reduce: return true
        default: return false
        }
    }

    /// Whether a resumed run restarts the block's sessions from scratch instead of resuming them.
    public var restartsSessionsOnResume: Bool {
        switch self {
        case .pool, .map, .llm, .reduce, .evaluator: return true
        default: return false
        }
    }
}
