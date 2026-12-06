/// An evaluator session that sends the run back to an earlier block until its goal is met.
///
/// The evaluator answers SUCCESS to ask for another iteration and LOOP_DONE once the goal is met.
public struct LoopBlock: Sendable, Hashable {
    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Earlier block the loop jumps back to; nil is kept on disk but invalid to run.
    public var loopBackToBlockID: String?
    /// What the loop should achieve before it stops.
    public var goal: String
    /// Most evaluator passes, at least 1.
    public var maxIterations: Int
    /// Model of the evaluator session.
    public var evaluatorModel: ModelChoice
    /// Agent whose conversation evaluates each iteration and whose settings judge it; nil runs an
    /// evaluator session of its own with ``evaluatorModel``.
    public var evaluatorAgentID: String?

    /// Creates a loop.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - loopBackToBlockID: Earlier block to jump back to.
    ///   - goal: Loop goal.
    ///   - maxIterations: Most evaluator passes.
    ///   - evaluatorModel: Evaluator model.
    ///   - evaluatorAgentID: Agent that evaluates, nil for inline Claude settings.
    public init(
        id: String,
        name: String,
        loopBackToBlockID: String?,
        goal: String,
        maxIterations: Int,
        evaluatorModel: ModelChoice,
        evaluatorAgentID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.loopBackToBlockID = loopBackToBlockID
        self.goal = goal
        self.maxIterations = maxIterations
        self.evaluatorModel = evaluatorModel
        self.evaluatorAgentID = evaluatorAgentID
    }

    /// The evaluator's task, before upstream context is added.
    public var evaluatorPrompt: String {
        "Loop evaluator (max \(maxIterations) iterations).\n\nGoal: \(goal)\n\nReport SUCCESS if a new iteration is needed, or LOOP_DONE if the goal is met."
    }
}
