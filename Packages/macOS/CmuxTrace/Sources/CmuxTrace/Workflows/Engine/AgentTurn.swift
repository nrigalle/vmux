/// A turn to give one of a run's agent conversations.
struct AgentTurn: Sendable {
    /// The conversation: the agent's own, or one of its numbered copies.
    let instance: WorkflowAgentInstance
    /// The agent, for its settings and name.
    let agent: WorkflowAgent
    /// What the agent is asked.
    let prompt: String
    /// Start a new conversation instead of continuing it, for a worker that restarts each iteration.
    let startsFresh: Bool

    /// Title of the conversation's sessions.
    var title: String { instance.title(agentName: agent.name) }
}
