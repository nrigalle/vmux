/// Where a workflow session's turns are read from: a Claude transcript or a Codex rollout.
public protocol WorkflowTurnSource: Actor {
    /// Whether a line written since the last call ends a turn that started at or after `sinceMs`,
    /// epoch milliseconds.
    func turnEnded(since sinceMs: Double) -> Bool
    /// The agent's latest reply among the lines read so far, empty when it wrote none.
    var lastAssistantText: String { get }
    /// The transcript's current size in bytes, nil while it does not exist.
    func transcriptSize() -> UInt64?
}
