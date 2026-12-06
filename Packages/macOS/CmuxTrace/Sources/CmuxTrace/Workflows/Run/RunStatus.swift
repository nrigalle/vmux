/// Where a whole run stands.
public enum RunStatus: String, Sendable, Hashable, CaseIterable {
    case running
    /// A block waits on a person (question, approval or table).
    case pausedNeedsInput = "paused-needs-input"
    case completed
    case failed
    case interrupted
}
