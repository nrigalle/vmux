extension WorkflowBlock {
    /// The agent conversations the block's sessions can run in: a numbered copy for each of several
    /// parallel workers sharing an agent and for each lane of a pool running several sessions at once,
    /// the agent's own conversation for every other use.
    var agentInstances: Set<WorkflowAgentInstance> {
        switch self {
        case let .parallel(block):
            var instances = Set(block.workers.compactMap { block.agentInstance(ofWorker: $0.id) })
            if let merger = block.mergerAgentID { instances.insert(WorkflowAgentInstance(agentID: merger)) }
            return instances
        case let .pool(block):
            return Set((1...block.laneCount).compactMap(block.agentInstance(lane:)))
        default:
            return Set(agentIDs.map { WorkflowAgentInstance(agentID: $0) })
        }
    }

    /// The conversation serving `slot`, nil when the slot runs inline settings or is a pool item (whose
    /// lane is only known while it runs).
    func agentInstance(for slot: WorkflowSessionSlot) -> WorkflowAgentInstance? {
        switch (self, slot) {
        case let (.parallel(block), .worker(workerID)):
            return block.agentInstance(ofWorker: workerID)
        case let (.parallel(block), .merger):
            return block.mergerAgentID.map { WorkflowAgentInstance(agentID: $0) }
        case (.parallel, _), (.pool, _), (_, .worker), (_, .merger), (_, .poolItem):
            return nil
        case (_, .main):
            return agentIDs.first.map { WorkflowAgentInstance(agentID: $0) }
        }
    }
}
