/// What an agent in a terminal is doing, as cmux's agent hooks report it.
public enum TraceAgentActivity: String, Sendable, Hashable, Codable {
    /// Available evidence does not establish current activity.
    case unknown
    /// Working on a turn.
    case running
    /// Turn finished, waiting for the next prompt, also after a provider error: the sidebar shows
    /// no failure state, a team member's supervisor is told instead.
    case idle
    /// Blocked on a permission or a question for the person.
    case needsInput

    /// Rank used to summarize several agents: whatever needs a person wins, then work in progress.
    public var priority: Int {
        switch self {
        case .needsInput: return 4
        case .running: return 2
        case .unknown: return 1
        case .idle: return 0
        }
    }
}
