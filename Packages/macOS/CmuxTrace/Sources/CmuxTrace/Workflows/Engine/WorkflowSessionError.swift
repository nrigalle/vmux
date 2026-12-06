/// Why a session could not start.
public struct WorkflowSessionError: Error, Sendable, Hashable {
    /// Explanation shown on the failed step.
    public let reason: String

    /// Creates an error.
    public init(reason: String) {
        self.reason = reason
    }
}
