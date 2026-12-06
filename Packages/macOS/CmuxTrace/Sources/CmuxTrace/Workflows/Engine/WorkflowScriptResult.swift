/// What a script produced.
public struct WorkflowScriptResult: Sendable, Hashable {
    /// Process exit code; 1 when the process ended without one.
    public let exitCode: Int32
    /// Captured standard output.
    public let standardOutput: String
    /// Captured standard error.
    public let standardError: String

    /// Creates a result.
    public init(exitCode: Int32, standardOutput: String, standardError: String) {
        self.exitCode = exitCode
        self.standardOutput = standardOutput
        self.standardError = standardError
    }
}
