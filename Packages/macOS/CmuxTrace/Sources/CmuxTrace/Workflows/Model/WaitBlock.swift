/// Pauses the run for a fixed time.
public struct WaitBlock: Sendable, Hashable {
    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Duration in milliseconds, at least 0; fractions are allowed.
    public var durationMs: Double

    /// Creates a wait.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - durationMs: Duration in milliseconds.
    public init(id: String, name: String, durationMs: Double) {
        self.id = id
        self.name = name
        self.durationMs = durationMs
    }
}
