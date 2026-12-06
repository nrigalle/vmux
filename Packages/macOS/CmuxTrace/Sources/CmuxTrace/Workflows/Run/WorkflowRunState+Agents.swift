extension WorkflowRunState {
    /// An agent conversation started or resumed a session; later steps continue that one.
    public mutating func applyAgentSessionStarted(_ instance: WorkflowAgentInstance, sessionID: String, provider: SessionProvider) {
        agentSessions[instance] = AgentSessionRecord(sessionID: sessionID, provider: provider)
    }
}
