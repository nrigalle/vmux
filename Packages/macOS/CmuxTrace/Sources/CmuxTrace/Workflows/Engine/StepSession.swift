/// Where a step's turn runs: a session of the step's own, started (or resumed) from a request, or the
/// next turn of one of the run's agent conversations.
enum StepSession: Sendable {
    /// A session the step owns and ends when it no longer needs it.
    case own(WorkflowSessionRequest)
    /// A turn of an agent conversation, which outlives the step while a later step needs it.
    case agent(AgentTurn)
}
