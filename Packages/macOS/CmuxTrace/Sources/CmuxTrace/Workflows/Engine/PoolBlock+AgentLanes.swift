extension PoolBlock {
    /// Sessions the pool runs at once: its concurrency, kept within bounds.
    var laneCount: Int { Self.clampedConcurrency(Double(concurrency)) }

    /// The conversation of lane `lane` (numbered from 1), which takes that lane's items one after the
    /// other: the agent's own when the pool runs one session at a time, else the agent's copy numbered
    /// by lane; nil for a pool without an agent.
    func agentInstance(lane: Int) -> WorkflowAgentInstance? {
        agentID.map { WorkflowAgentInstance(agentID: $0, copy: laneCount > 1 ? lane : nil) }
    }
}
