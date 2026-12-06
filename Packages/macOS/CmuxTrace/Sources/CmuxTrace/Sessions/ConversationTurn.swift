/// One message of a conversation as a person reads it: who spoke and the text.
public struct ConversationTurn: Sendable, Hashable {
    /// Who wrote the message.
    public enum Role: String, Sendable, Hashable {
        case user
        case assistant
    }

    /// Who wrote the message.
    public let role: Role
    /// The message text, possibly cut at the reader's per-turn limit.
    public let text: String

    /// Creates a turn.
    public init(role: Role, text: String) {
        self.role = role
        self.text = text
    }
}
