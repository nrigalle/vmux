/// How the Workflows page shows a run.
public enum WorkflowRunTab: String, Sendable, Hashable {
    /// Its terminals, with the step rail and the progress and attention bars around them.
    case live
    /// The workflow as it ran, each node in its state.
    case graph
    /// Its steps as a timeline.
    case activity
}
