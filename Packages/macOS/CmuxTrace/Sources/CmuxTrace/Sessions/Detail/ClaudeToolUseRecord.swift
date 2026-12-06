/// The `tool_use` blocks of a Claude Code assistant line, other content blocks skipped, and the agent the
/// line is attributed to.
struct ClaudeToolUseRecord: Decodable, Sendable {
    let toolUses: [ClaudeToolUse]
    /// The subagent's type Claude Code records on each line of a subagent transcript, such as `Explore`;
    /// nil on the session's own lines.
    let agent: String?

    private enum CodingKeys: String, CodingKey {
        case message
        case agent = "attributionAgent"
    }

    private enum MessageKeys: String, CodingKey {
        case content
    }

    /// A content block, kept when it is a tool call.
    private struct Block: Decodable {
        let toolUse: ClaudeToolUse?

        init(from decoder: any Decoder) throws {
            toolUse = try? ClaudeToolUse(from: decoder)
        }
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        let message = try root.nestedContainer(keyedBy: MessageKeys.self, forKey: .message)
        toolUses = ((try? message.decode([Block].self, forKey: .content)) ?? []).compactMap(\.toolUse)
        agent = root.nonEmptyString(forKey: .agent)
    }
}
