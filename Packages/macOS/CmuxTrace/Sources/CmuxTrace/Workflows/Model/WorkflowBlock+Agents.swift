/// The workflow agents a block names.
extension WorkflowBlock {
    /// Ids of the agents the block names, in field order: a parallel block's workers then its merger, a
    /// message's target. An id repeats when several workers share an agent.
    public var agentIDs: [String] {
        switch self {
        case let .worker(block): return block.agentID.map { [$0] } ?? []
        case let .parallel(block): return block.workers.compactMap(\.agentID) + (block.mergerAgentID.map { [$0] } ?? [])
        case let .loop(block): return block.evaluatorAgentID.map { [$0] } ?? []
        case let .reduce(block): return block.mergerAgentID.map { [$0] } ?? []
        case let .llm(block): return block.agentID.map { [$0] } ?? []
        case let .evaluator(block): return block.evaluatorAgentID.map { [$0] } ?? []
        case let .map(block): return block.agentID.map { [$0] } ?? []
        case let .pool(block): return block.agentID.map { [$0] } ?? []
        case let .message(block): return [block.targetAgentID]
        case .script, .http, .file, .condition, .wait, .approval, .input: return []
        }
    }
}
