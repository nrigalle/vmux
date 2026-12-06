/// The parts of a Claude Code `user` transcript line needed to find the session's first typed prompt.
struct ClaudePromptRecord: Decodable, Sendable {
    let type: String?
    let isHuman: Bool
    let timestamp: String?
    let isSidechain: Bool
    let cwd: String?
    let gitBranch: String?
    /// The first text the line carries: a string `content`, or the first `text` block of an array.
    let firstText: String?

    private enum CodingKeys: String, CodingKey {
        case type, timestamp, isSidechain, cwd, gitBranch, message, origin, promptSource, isMeta
    }

    private struct Origin: Decodable { let kind: String }

    private enum MessageKeys: String, CodingKey {
        case content
    }

    private struct Block: Decodable {
        let type: String?
        let text: String?
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        type = root.nonEmptyString(forKey: .type)
        let origin = try root.decodeIfPresent(Origin.self, forKey: .origin)
        let source = root.nonEmptyString(forKey: .promptSource)
        isHuman = origin.map { $0.kind == "human" || $0.kind == "composer" }
            ?? (source == nil || source == "typed" || source == "sdk")
        
        timestamp = root.nonEmptyString(forKey: .timestamp)
        isSidechain = (try? root.decodeIfPresent(Bool.self, forKey: .isSidechain)) == true
        cwd = root.nonEmptyString(forKey: .cwd)
        gitBranch = root.nonEmptyString(forKey: .gitBranch)

        guard let message = try? root.nestedContainer(keyedBy: MessageKeys.self, forKey: .message) else {
            firstText = nil
            return
        }
        if let text = try? message.decode(String.self, forKey: .content) {
            firstText = text
        } else if let blocks = try? message.decode([Block].self, forKey: .content) {
            firstText = blocks.first { $0.type == "text" }?.text
        } else {
            firstText = nil
        }
    }
}
