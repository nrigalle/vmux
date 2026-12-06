/// What the Workflows page shows for the selected workflow.
public enum WorkflowPageMode: String, Sendable, Hashable, CaseIterable {
    /// Its blocks, to edit.
    case definition
    /// One of its runs, to follow and answer.
    case runs
}
