/// Combines a list variable into one value, by joining it or with a Claude session.
public struct ReduceBlock: Sendable, Hashable {
    /// How the list is combined.
    public enum Mode: String, Sendable, Hashable, CaseIterable {
        /// Non-blank trimmed lines joined with ``ReduceBlock/separator``.
        case concat
        /// A judged Claude session given ``ReduceBlock/mergerGoal`` and the list.
        case llm
    }

    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Variable holding the list, one item per line.
    public var inputVar: String
    /// Combination mode.
    public var mode: Mode
    /// Separator for ``Mode/concat``, used as written.
    public var separator: String
    /// Goal for ``Mode/llm``, interpolated with bare variables.
    public var mergerGoal: String
    /// Model for ``Mode/llm``.
    public var mergerModel: ModelChoice
    /// Variable receiving the result, or nil.
    public var outputVar: String?
    /// Agent whose conversation combines the list in ``Mode/llm``; nil runs a session of its own with
    /// ``mergerModel``.
    public var mergerAgentID: String?

    /// Creates a reduce block.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - inputVar: List variable.
    ///   - mode: Combination mode.
    ///   - separator: Join separator.
    ///   - mergerGoal: Session goal.
    ///   - mergerModel: Session model.
    ///   - outputVar: Output variable.
    ///   - mergerAgentID: Agent that combines, nil for inline Claude settings.
    public init(
        id: String,
        name: String,
        inputVar: String,
        mode: Mode,
        separator: String,
        mergerGoal: String,
        mergerModel: ModelChoice,
        outputVar: String?,
        mergerAgentID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.inputVar = inputVar
        self.mode = mode
        self.separator = separator
        self.mergerGoal = mergerGoal
        self.mergerModel = mergerModel
        self.outputVar = outputVar
        self.mergerAgentID = mergerAgentID
    }

    /// The session prompt of ``Mode/llm``: the interpolated goal followed by the list.
    /// - Parameters:
    ///   - interpolatedGoal: ``mergerGoal`` after interpolation.
    ///   - input: Value of ``inputVar``.
    public func sessionPrompt(interpolatedGoal: String, input: String) -> String {
        "\(interpolatedGoal)\n\n<input>\n\(input)\n</input>"
    }

    /// The ``Mode/concat`` result: non-blank trimmed lines of `input` joined with ``separator``.
    public func concatenated(_ input: String) -> String {
        input.javaScriptLines
            .map(\.javaScriptTrimmed)
            .filter { !$0.isEmpty }
            .joined(separator: separator)
    }
}
