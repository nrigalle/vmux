/// One row of a run's step rail: a step, a parallel group or one of its workers.
struct WorkflowRunRailRow: Identifiable, Equatable {
    let id: String
    let title: String
    /// Second line: the agent and what it is doing, or the step's state.
    let detail: String
    let state: WorkflowGlyphState
    /// Nesting level: 0 for steps, 1 for a parallel group's workers and merger.
    let level: Int
    /// Whether the row heads a parallel group (32 pt, no second line).
    let isGroup: Bool
    /// The canvas node the row stands for.
    let target: WorkflowSelection
}
