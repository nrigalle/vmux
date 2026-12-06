/// Pauses the run until a person fills a table; the rows become one JSON object per line.
public struct InputBlock: Sendable, Hashable {
    /// Message shown when a message interpolates to nothing.
    public static let defaultMessage = "Fill in the table to continue."
    /// Most rows accepted in one submission.
    public static let maxRows = 500

    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Instructions, interpolated with bare variables.
    public var message: String
    /// Columns in display order; row JSON keys follow this order.
    public var columns: [InputColumn]
    /// Variable receiving the rows, or nil.
    public var outputVar: String?

    /// Creates an input step.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - message: Instructions.
    ///   - columns: Columns.
    ///   - outputVar: Output variable.
    public init(id: String, name: String, message: String, columns: [InputColumn], outputVar: String?) {
        self.id = id
        self.name = name
        self.message = message
        self.columns = columns
        self.outputVar = outputVar
    }
}
