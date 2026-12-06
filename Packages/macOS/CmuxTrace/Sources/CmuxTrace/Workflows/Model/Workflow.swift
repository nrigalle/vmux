/// A saved workflow: blocks run in order, plus the triggers that start it.
///
/// Stored as schema version 1 JSON (the format Claude Trace calls a pipeline). A workflow with no
/// blocks is valid to store but not to run.
public struct Workflow: Sendable, Hashable {
    /// Schema version written to and required in workflow files.
    public static let schemaVersion = 1

    /// Storage id, see ``WorkflowIdentifiers/workflowID(name:createdAtMs:)``.
    public var id: String
    /// Display name.
    public var name: String
    /// Creation time, epoch milliseconds.
    public var createdAtMs: Double
    /// Last save time, epoch milliseconds.
    public var updatedAtMs: Double
    /// Blocks in execution order.
    public var blocks: [WorkflowBlock]
    /// Triggers in display order.
    public var triggers: [WorkflowTrigger]
    /// Named agents whose conversations steps continue, in display order.
    public var agents: [WorkflowAgent]
    /// Agent whose provider, model and effort judge every step (evaluators and loops with an evaluator
    /// agent excepted); nil judges with Claude's judge model.
    public var judgeAgentID: String?

    /// Creates a workflow.
    /// - Parameters:
    ///   - id: Storage id.
    ///   - name: Display name.
    ///   - createdAtMs: Creation time.
    ///   - updatedAtMs: Last save time.
    ///   - blocks: Blocks.
    ///   - triggers: Triggers.
    ///   - agents: Named agents.
    ///   - judgeAgentID: Agent that judges, nil for the default judge.
    public init(
        id: String,
        name: String,
        createdAtMs: Double,
        updatedAtMs: Double,
        blocks: [WorkflowBlock],
        triggers: [WorkflowTrigger] = [],
        agents: [WorkflowAgent] = [],
        judgeAgentID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
        self.blocks = blocks
        self.triggers = triggers
        self.agents = agents
        self.judgeAgentID = judgeAgentID
    }

    /// The block with `id`, or nil.
    public func block(withID id: String) -> WorkflowBlock? {
        blocks.first { $0.id == id }
    }

    /// The agent with `id`, or nil.
    public func agent(withID id: String) -> WorkflowAgent? {
        agents.first { $0.id == id }
    }

    /// Position of the first block with `id`, or nil.
    public func index(ofBlock id: String) -> Int? {
        blocks.firstIndex { $0.id == id }
    }
}
