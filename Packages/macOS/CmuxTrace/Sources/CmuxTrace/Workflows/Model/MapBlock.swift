/// One Claude session per list item, one after the other; answers are joined with newlines.
public struct MapBlock: Sendable, Hashable {
    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// The list: a variable name, a `${...}` template, or a file in the workflow folder.
    public var listVar: String
    /// Variable bound to the current item while its prompt is interpolated.
    public var itemVar: String
    /// Prompt run per item, interpolated with bare variables.
    public var prompt: String
    /// Model of each session.
    public var model: ModelChoice
    /// Reasoning effort of each session.
    public var effort: EffortLevel
    /// Variable receiving the joined answers, or nil.
    public var outputVar: String?
    /// Agent whose conversation takes the items one after the other; nil runs a session per item with
    /// ``model`` and ``effort``.
    public var agentID: String?

    /// Creates a map block.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - listVar: List source.
    ///   - itemVar: Item variable.
    ///   - prompt: Prompt per item.
    ///   - model: Model.
    ///   - effort: Effort.
    ///   - outputVar: Output variable.
    ///   - agentID: Agent that takes the items, nil for inline Claude settings.
    public init(
        id: String,
        name: String,
        listVar: String,
        itemVar: String,
        prompt: String,
        model: ModelChoice,
        effort: EffortLevel,
        outputVar: String?,
        agentID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.listVar = listVar
        self.itemVar = itemVar
        self.prompt = prompt
        self.model = model
        self.effort = effort
        self.outputVar = outputVar
        self.agentID = agentID
    }
}
