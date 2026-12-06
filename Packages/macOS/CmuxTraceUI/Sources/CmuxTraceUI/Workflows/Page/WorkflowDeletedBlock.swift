import CmuxTrace

/// A step just removed from a workflow, kept so Undo can put it back where it was.
struct WorkflowDeletedBlock: Equatable {
    let workflowID: String
    let block: WorkflowBlock
    /// Its position before removal.
    let index: Int
}
