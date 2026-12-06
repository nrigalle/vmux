/// Which of a block's live sessions to address, see ``WorkflowEngine/reveal(runID:blockID:sub:)``.
public enum WorkflowSessionSlot: Sendable, Hashable {
    /// The block's own session: a worker, a loop evaluator, an llm or evaluator turn, a map item, an
    /// llm reduce or a message's agent turn.
    case main
    /// A parallel worker's session, by worker id.
    case worker(String)
    /// A parallel block's merger session.
    case merger
    /// A pool item's session, by zero-based position in the list.
    case poolItem(Int)
}
