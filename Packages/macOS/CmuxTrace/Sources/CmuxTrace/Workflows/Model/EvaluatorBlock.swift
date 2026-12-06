/// A gate: one Claude session checks a goal and one judgement decides whether the run continues.
public struct EvaluatorBlock: Sendable, Hashable {
    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// What must hold, interpolated with bare variables.
    public var goal: String
    /// Model of the evaluator session.
    public var evaluatorModel: ModelChoice
    /// Agent whose conversation checks the goal and whose settings judge it; nil runs a session of its
    /// own with ``evaluatorModel``.
    public var evaluatorAgentID: String?

    /// Creates an evaluator.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - goal: Goal.
    ///   - evaluatorModel: Model.
    ///   - evaluatorAgentID: Agent that evaluates, nil for inline Claude settings.
    public init(id: String, name: String, goal: String, evaluatorModel: ModelChoice, evaluatorAgentID: String? = nil) {
        self.id = id
        self.name = name
        self.goal = goal
        self.evaluatorModel = evaluatorModel
        self.evaluatorAgentID = evaluatorAgentID
    }
}
