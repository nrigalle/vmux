/// Where a block, parallel worker or merger stands in a run.
public enum BlockStatus: String, Sendable, Hashable, CaseIterable {
    /// Not started.
    case pending
    /// A session or step is working.
    case running
    /// The turn ended and the orchestrator is deciding.
    case judging
    case done
    /// Jumped over by a false condition.
    case skipped
    /// Waiting on a person: a question, an approval or a table.
    case stuck
    case failed
    /// Stopped by the user or by the app quitting.
    case interrupted

    /// Whether the status never changes again in this attempt: done, skipped, failed or interrupted.
    public var isTerminal: Bool {
        switch self {
        case .done, .skipped, .failed, .interrupted: return true
        case .pending, .running, .judging, .stuck: return false
        }
    }
}
