/// Workers that run at the same time, followed by a merger session that combines their results.
public struct ParallelBlock: Sendable, Hashable {
    /// Most workers a parallel block may start at once.
    public static let maxWorkers = 20

    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Workers, each with an id unique inside the block.
    public var workers: [WorkerBlock]
    /// What merging the workers' results should produce.
    public var mergerGoal: String
    /// Model of the merger session.
    public var mergerModel: ModelChoice
    /// Agent whose conversation merges; nil runs a merger session of its own with ``mergerModel``.
    public var mergerAgentID: String?

    /// Creates a parallel block.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - workers: Workers.
    ///   - mergerGoal: Merger goal.
    ///   - mergerModel: Merger model.
    ///   - mergerAgentID: Agent that merges, nil for inline Claude settings.
    public init(id: String, name: String, workers: [WorkerBlock], mergerGoal: String, mergerModel: ModelChoice, mergerAgentID: String? = nil) {
        self.id = id
        self.name = name
        self.workers = workers
        self.mergerGoal = mergerGoal
        self.mergerModel = mergerModel
        self.mergerAgentID = mergerAgentID
    }
}
