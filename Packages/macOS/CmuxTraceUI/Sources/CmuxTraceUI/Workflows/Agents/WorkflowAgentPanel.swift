/// What the inspector shows instead of a step: the workflow's agents, or one agent's editor.
enum WorkflowAgentPanel: Hashable {
    /// Every agent of the workflow.
    case roster
    /// One agent's editor; Back returns to the step it was opened from, or to the roster.
    case agent(id: String, returnTo: WorkflowSelection?)
}
