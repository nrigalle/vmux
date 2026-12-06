/// One conversation of a workflow agent within a run: the agent's own, or one of its numbered copies
/// when a step runs the agent several times at once (parallel workers sharing it, a pool draining with
/// it several sessions at a time).
public struct WorkflowAgentInstance: Sendable, Hashable {
    /// The agent.
    public let agentID: String
    /// Copy number from 1; nil for the agent's own conversation.
    public let copy: Int?

    /// Creates an instance key.
    /// - Parameters:
    ///   - agentID: The agent.
    ///   - copy: Copy number from 1, nil for the agent's own conversation.
    public init(agentID: String, copy: Int? = nil) {
        self.agentID = agentID
        self.copy = copy
    }

    /// Title of the instance's sessions: the agent's name, followed by the copy number for a copy.
    public func title(agentName: String) -> String {
        copy.map { "\(agentName) \($0)" } ?? agentName
    }
}
