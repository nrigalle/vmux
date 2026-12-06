extension WorkflowRunState {
    /// The agent conversations a step still to come can continue: those of pending blocks, and those of
    /// every block in the range of a loop still to evaluate whose next evaluation can jump back (it
    /// has an iteration left after it).
    func agentInstancesStillNeeded() -> Set<WorkflowAgentInstance> {
        var needed = Set<WorkflowAgentInstance>()
        for definition in workflowSnapshot.blocks where blockRun(definition.id)?.status == .pending {
            needed.formUnion(definition.agentInstances)
        }
        for case let .loop(loop) in workflowSnapshot.blocks {
            // Each evaluation adds a session to the loop block, so its count is the evaluations done.
            guard let evaluator = blockRun(loop.id), evaluator.status == .pending, evaluator.sessions.count + 1 < loop.maxIterations else { continue }
            for id in workflowSnapshot.blocksInLoop(loop) {
                needed.formUnion(workflowSnapshot.block(withID: id)?.agentInstances ?? [])
            }
        }
        return needed
    }
}
