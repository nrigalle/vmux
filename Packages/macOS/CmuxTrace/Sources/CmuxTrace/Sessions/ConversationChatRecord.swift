/// The text of one chat message in a Claude transcript or Codex rollout line, in any known format.
///
/// Claude: `user` lines (a string `content` or `text` blocks) and `assistant` lines (`text` blocks),
/// sidechains excluded. Codex: legacy `user_message` / `agent_message` events, and `item_completed`
/// events carrying `UserMessage` / `AgentMessage` items.
struct ConversationChatRecord: Decodable, Sendable {
    let role: ConversationTurn.Role?
    let text: String?

    private enum RootKeys: String, CodingKey {
        case type, isSidechain, message, payload
    }

    private enum MessageKeys: String, CodingKey {
        case content
    }

    private enum PayloadKeys: String, CodingKey {
        case type, message, item
    }

    private enum ItemKeys: String, CodingKey {
        case type, content
    }

    private struct Part: Decodable {
        let type: String?
        let text: String?
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: RootKeys.self)
        switch root.nonEmptyString(forKey: .type) {
        case "user", "assistant":
            let isSidechain = (try? root.decodeIfPresent(Bool.self, forKey: .isSidechain)) == true
            guard !isSidechain, let message = try? root.nestedContainer(keyedBy: MessageKeys.self, forKey: .message) else {
                (role, text) = (nil, nil)
                return
            }
            role = root.nonEmptyString(forKey: .type) == "user" ? .user : .assistant
            if let string = try? message.decode(String.self, forKey: .content) {
                text = string
            } else {
                text = Self.join(try? message.decode([Part].self, forKey: .content))
            }
        case "event_msg":
            let payload = try root.nestedContainer(keyedBy: PayloadKeys.self, forKey: .payload)
            switch payload.nonEmptyString(forKey: .type) {
            case "user_message":
                (role, text) = (.user, payload.nonEmptyString(forKey: .message))
            case "agent_message":
                (role, text) = (.assistant, payload.nonEmptyString(forKey: .message))
            case "item_completed":
                let item = try? payload.nestedContainer(keyedBy: ItemKeys.self, forKey: .item)
                switch item?.nonEmptyString(forKey: .type) {
                case "UserMessage": role = .user
                case "AgentMessage": role = .assistant
                default: role = nil
                }
                text = role == nil ? nil : Self.join(try? item?.decode([Part].self, forKey: .content))
            default:
                (role, text) = (nil, nil)
            }
        default:
            (role, text) = (nil, nil)
        }
    }

    /// Text parts joined by blank lines; part types are `text` (Claude, Codex users) or `Text` (Codex agents).
    private static func join(_ parts: [Part]?) -> String? {
        let texts = (parts ?? []).compactMap { $0.type?.lowercased() == "text" ? $0.text : nil }
        return texts.isEmpty ? nil : texts.joined(separator: "\n\n")
    }
}
