/// An interactive Claude session given a task, judged by the orchestrator after every turn.
public struct WorkerBlock: Sendable, Hashable {
    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Task sent on the command line, interpolated with bare variables.
    public var prompt: String
    /// Model of the session.
    public var model: ModelChoice
    /// Reasoning effort of the session.
    public var effort: EffortLevel
    /// Start a new conversation on every loop iteration instead of resuming the previous one.
    public var restartEachIteration: Bool
    /// Agent whose conversation runs the task; nil runs a session of its own with ``model`` and ``effort``.
    public var agentID: String?

    /// Creates a worker.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - prompt: Task.
    ///   - model: Model.
    ///   - effort: Effort.
    ///   - restartEachIteration: Whether each loop iteration starts fresh.
    ///   - agentID: Agent that runs the task, nil for inline Claude settings.
    public init(
        id: String,
        name: String,
        prompt: String,
        model: ModelChoice,
        effort: EffortLevel,
        restartEachIteration: Bool = false,
        agentID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.model = model
        self.effort = effort
        self.restartEachIteration = restartEachIteration
        self.agentID = agentID
    }
}
