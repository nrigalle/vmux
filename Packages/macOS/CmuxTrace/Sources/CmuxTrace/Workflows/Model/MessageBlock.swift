/// Sends a message to one of the workflow's agents: the text is pasted into its conversation as the
/// next turn, the way a person talks to an agent by hand.
///
/// The output is the agent's reply (its last message of that turn), or empty when the step does not
/// wait for one.
public struct MessageBlock: Sendable, Hashable {
    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// Agent the message goes to; an earlier step must use it.
    public var targetAgentID: String
    /// The message, interpolated with bare variables like prompts.
    public var text: String
    /// Whether the step waits for the reply turn to end; when false the agent keeps working while the
    /// run goes on.
    public var waitsForReply: Bool
    /// What the reply must achieve, judged like a patient session's turn; nil accepts any reply.
    public var goal: String?
    /// Variable receiving the reply, or nil.
    public var outputVar: String?

    /// Creates a message step.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - targetAgentID: Agent the message goes to.
    ///   - text: The message.
    ///   - waitsForReply: Whether the step waits for the reply.
    ///   - goal: What the reply must achieve, nil to accept any reply.
    ///   - outputVar: Output variable.
    public init(
        id: String,
        name: String,
        targetAgentID: String,
        text: String,
        waitsForReply: Bool = true,
        goal: String? = nil,
        outputVar: String? = nil
    ) {
        self.id = id
        self.name = name
        self.targetAgentID = targetAgentID
        self.text = text
        self.waitsForReply = waitsForReply
        self.goal = goal
        self.outputVar = outputVar
    }
}
