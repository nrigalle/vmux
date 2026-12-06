/// How often the session used one tool.
public struct SessionToolStat: Sendable, Hashable, Identifiable {
    /// Tool name as the agent called it, such as `Bash`, `Edit` or `exec_command`.
    public let name: String
    /// Calls made.
    public let calls: Int
    /// Calls whose result was an error.
    public let failures: Int

    public var id: String { name }

    /// Creates a statistic.
    public init(name: String, calls: Int, failures: Int) {
        self.name = name
        self.calls = calls
        self.failures = failures
    }
}
