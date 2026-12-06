/// The editor's changes to a workflow; references between blocks, and from blocks to agents, stay valid.
extension Workflow {
    /// Inserts `block` at `index`, clamped to the block list.
    public mutating func insert(_ block: WorkflowBlock, at index: Int) {
        blocks.insert(block, at: min(max(index, 0), blocks.count))
    }

    /// Replaces the block that has `block`'s id; no change when none has it.
    public mutating func update(_ block: WorkflowBlock) {
        guard let index = index(ofBlock: block.id) else { return }
        blocks[index] = block
    }

    /// Removes a block. Loops that went back to it and conditions that skipped to it lose their target.
    public mutating func removeBlock(_ id: String) {
        blocks.removeAll { $0.id == id }
        blocks = blocks.map { block in
            switch block {
            case var .loop(loop) where loop.loopBackToBlockID == id:
                loop.loopBackToBlockID = nil
                return .loop(loop)
            case var .condition(condition) where condition.skipToBlockID == id:
                condition.skipToBlockID = nil
                return .condition(condition)
            default:
                return block
            }
        }
    }

    /// Replaces the agent that has `agent`'s id, or adds it at the end.
    public mutating func updateAgent(_ agent: WorkflowAgent) {
        if let index = agents.firstIndex(where: { $0.id == agent.id }) {
            agents[index] = agent
        } else {
            agents.append(agent)
        }
    }

    /// Removes an agent. Steps that ran in it go back to their inline Claude settings, the judge to the
    /// default one, and messages to it lose their target.
    public mutating func removeAgent(_ id: String) {
        agents.removeAll { $0.id == id }
        if judgeAgentID == id { judgeAgentID = nil }
        blocks = blocks.map { $0.forgettingAgent(id) }
    }

    /// Moves a block `offset` places, clamped to the list. Validation reports a loop target that now
    /// comes after its loop, or a skip target that now comes before its condition.
    public mutating func moveBlock(_ id: String, by offset: Int) {
        guard let from = index(ofBlock: id) else { return }
        let to = min(max(from + offset, 0), blocks.count - 1)
        guard to != from else { return }
        blocks.insert(blocks.remove(at: from), at: to)
    }
}
