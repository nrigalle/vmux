/// One reason a workflow is invalid, with the message shown to the user.
public struct WorkflowValidationError: Sendable, Hashable {
    /// Machine-readable reason.
    public let code: WorkflowValidationCode
    /// Sentence shown to the user.
    public let message: String
    /// Top-level block the error belongs to (a parallel worker's errors carry the parallel block's id).
    public let blockID: String?

    /// Creates an error.
    /// - Parameters:
    ///   - code: Reason.
    ///   - message: Sentence shown to the user.
    ///   - blockID: Block concerned, or nil for workflow-level errors.
    public init(code: WorkflowValidationCode, message: String, blockID: String? = nil) {
        self.code = code
        self.message = message
        self.blockID = blockID
    }
}
