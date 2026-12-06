/// A user turn in either rollout format: legacy `event_msg` / `user_message`, or `event_msg` /
/// `item_completed` with a `UserMessage` item (Codex CLI 0.149 and later).
struct CodexUserMessageRecord: Decodable, Sendable {
    let timestamp: String?
    let text: String?

    private enum CodingKeys: String, CodingKey {
        case timestamp, payload
    }

    private enum PayloadKeys: String, CodingKey {
        case type, message, item
    }

    private enum ItemKeys: String, CodingKey {
        case type, content
    }

    private struct ContentPart: Decodable {
        let type: String?
        let text: String?
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = root.nonEmptyString(forKey: .timestamp)
        let payload = try root.nestedContainer(keyedBy: PayloadKeys.self, forKey: .payload)
        switch payload.nonEmptyString(forKey: .type) {
        case "user_message":
            text = payload.nonEmptyString(forKey: .message)
        case "item_completed":
            guard let item = try? payload.nestedContainer(keyedBy: ItemKeys.self, forKey: .item),
                  item.nonEmptyString(forKey: .type) == "UserMessage",
                  let parts = try? item.decode([ContentPart].self, forKey: .content)
            else {
                text = nil
                return
            }
            let joined = parts.compactMap { $0.type?.lowercased() == "text" ? $0.text : nil }.joined(separator: "\n")
            text = joined.isEmpty ? nil : joined
        default:
            text = nil
        }
    }
}
