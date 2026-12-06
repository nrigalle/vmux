/// Why a script, request or file step failed, worded for the step's failure reason.
public struct WorkflowStepError: Error, Sendable, Hashable {
    /// Explanation shown on the failed step.
    public let reason: String

    /// Creates an error.
    public init(reason: String) {
        self.reason = reason
    }
}
