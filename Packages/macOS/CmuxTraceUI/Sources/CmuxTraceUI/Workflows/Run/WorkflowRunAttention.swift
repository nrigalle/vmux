/// A question a run waits on: who asks it and what, and the node whose session answers it.
struct WorkflowRunAttention: Identifiable, Equatable {
    /// The node that waits.
    let target: WorkflowSelection
    /// The step or agent name, never truncated.
    let asker: String
    /// The question, truncated first.
    let question: String

    var id: WorkflowSelection { target }
}
