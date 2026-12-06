/// One Claude turn whose answer becomes the block output; not judged.
public struct LLMBlock: Sendable, Hashable {
    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Prompt, interpolated with bare variables.
    public var prompt: String
    /// Model of the session.
    public var model: ModelChoice
    /// Reasoning effort of the session.
    public var effort: EffortLevel
    /// Variable receiving the answer, or nil.
    public var outputVar: String?
    /// Agent whose conversation answers; nil runs a session of its own with ``model`` and ``effort``.
    public var agentID: String?

    /// Creates an LLM block.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - prompt: Prompt.
    ///   - model: Model.
    ///   - effort: Effort.
    ///   - outputVar: Output variable.
    ///   - agentID: Agent that answers, nil for inline Claude settings.
    public init(id: String, name: String, prompt: String, model: ModelChoice, effort: EffortLevel, outputVar: String?, agentID: String? = nil) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.model = model
        self.effort = effort
        self.outputVar = outputVar
        self.agentID = agentID
    }
}
