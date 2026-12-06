public import Foundation

/// One line of the session timeline.
public struct SessionDetailEvent: Sendable, Hashable, Identifiable {
    /// What happened.
    public enum Kind: String, Sendable, Hashable {
        /// The person sent a prompt.
        case prompt
        /// The agent called a tool.
        case toolCall
        /// The conversation was compacted.
        case compaction
    }

    /// Position in the transcript, stable across reads of the same file.
    public let id: Int
    /// When it happened, nil when the line had no time.
    public let date: Date?
    /// What happened.
    public let kind: Kind
    /// Tool name for tool calls.
    public let tool: String?
    /// One line: the command, path or pattern of a tool call, or the prompt's start.
    public let summary: String
    /// Whether the tool call's result was an error.
    public let failed: Bool

    /// Creates an event.
    public init(id: Int, date: Date?, kind: Kind, tool: String?, summary: String, failed: Bool) {
        self.id = id
        self.date = date
        self.kind = kind
        self.tool = tool
        self.summary = summary
        self.failed = failed
    }
}
