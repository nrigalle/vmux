/// How waiting for a session's turn ended.
public enum WorkflowTurnEnd: Sendable, Hashable {
    /// The assistant finished its turn and waits for the next prompt.
    case stopped
    /// The agent is blocked on a permission prompt or a question.
    case needsInput
    /// The agent process exited before finishing its turn.
    case processExited
    /// The person closed the session's terminal.
    case terminalClosed
    /// The run was stopped.
    case aborted
}
