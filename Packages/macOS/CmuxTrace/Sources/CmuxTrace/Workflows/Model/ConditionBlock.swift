/// Evaluates an expression; when false, skips the following blocks up to a rejoin point.
public struct ConditionBlock: Sendable, Hashable {
    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Expression such as `${vars.status} == done`; see ``InterpolationContext/evaluateCondition(_:)``.
    public var expression: String
    /// Later block where the run resumes when false, or nil to skip to the end.
    public var skipToBlockID: String?

    /// Creates a condition.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - expression: Expression.
    ///   - skipToBlockID: Rejoin block, or nil for the end.
    public init(id: String, name: String, expression: String, skipToBlockID: String?) {
        self.id = id
        self.name = name
        self.expression = expression
        self.skipToBlockID = skipToBlockID
    }
}
