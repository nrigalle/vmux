/// Dropping a removed agent from the blocks that name it.
extension WorkflowBlock {
    /// The same block without references to agent `id`: its sessions use the inline Claude settings,
    /// and a message to it keeps no target.
    func forgettingAgent(_ id: String) -> WorkflowBlock {
        switch self {
        case var .worker(block):
            if block.agentID == id { block.agentID = nil }
            return .worker(block)
        case var .parallel(block):
            for index in block.workers.indices where block.workers[index].agentID == id {
                block.workers[index].agentID = nil
            }
            if block.mergerAgentID == id { block.mergerAgentID = nil }
            return .parallel(block)
        case var .loop(block):
            if block.evaluatorAgentID == id { block.evaluatorAgentID = nil }
            return .loop(block)
        case var .reduce(block):
            if block.mergerAgentID == id { block.mergerAgentID = nil }
            return .reduce(block)
        case var .llm(block):
            if block.agentID == id { block.agentID = nil }
            return .llm(block)
        case var .evaluator(block):
            if block.evaluatorAgentID == id { block.evaluatorAgentID = nil }
            return .evaluator(block)
        case var .map(block):
            if block.agentID == id { block.agentID = nil }
            return .map(block)
        case var .pool(block):
            if block.agentID == id { block.agentID = nil }
            return .pool(block)
        case var .message(block):
            if block.targetAgentID == id { block.targetAgentID = "" }
            return .message(block)
        case .script, .http, .file, .condition, .wait, .approval, .input:
            return self
        }
    }
}
