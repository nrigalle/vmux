extension ParallelBlock {
    /// The conversation a worker runs in: its agent's own when it is the block's only worker on that
    /// agent, else the agent's copy numbered by the worker's place among the workers sharing it; nil
    /// for a worker without an agent.
    func agentInstance(ofWorker workerID: String) -> WorkflowAgentInstance? {
        guard let agentID = workers.first(where: { $0.id == workerID })?.agentID else { return nil }
        let sharing = workers.filter { $0.agentID == agentID }
        guard sharing.count > 1, let place = sharing.firstIndex(where: { $0.id == workerID }) else {
            return WorkflowAgentInstance(agentID: agentID)
        }
        return WorkflowAgentInstance(agentID: agentID, copy: place + 1)
    }
}
