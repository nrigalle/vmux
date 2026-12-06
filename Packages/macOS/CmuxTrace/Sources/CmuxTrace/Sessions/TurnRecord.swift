/// The parts of a Claude transcript line that tell whether a turn ended and what the assistant said.
struct TurnRecord: Decodable, Sendable {
    let type: String?
    let timestamp: String?
    let isSidechain: Bool
    let stopReason: String?
    /// The last `text` block of an assistant line, if any.
    let lastText: String?

    private enum RootKeys: String, CodingKey {
        case type, timestamp, isSidechain, message
    }

    private enum MessageKeys: String, CodingKey {
        case stopReason = "stop_reason"
        case content
    }

    private struct Block: Decodable {
        let type: String?
        let text: String?
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: RootKeys.self)
        type = root.nonEmptyString(forKey: .type)
        timestamp = root.nonEmptyString(forKey: .timestamp)
        isSidechain = (try? root.decodeIfPresent(Bool.self, forKey: .isSidechain)) == true
        let message = try? root.nestedContainer(keyedBy: MessageKeys.self, forKey: .message)
        stopReason = message?.nonEmptyString(forKey: .stopReason)
        let blocks = (try? message?.decode([Block].self, forKey: .content)) ?? []
        lastText = blocks.last { $0.type == "text" && !($0.text ?? "").isEmpty }?.text
    }
}
