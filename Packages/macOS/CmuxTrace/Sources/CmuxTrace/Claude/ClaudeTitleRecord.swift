/// A Claude Code `ai-title` or `custom-title` transcript line.
struct ClaudeTitleRecord: Decodable, Sendable {
    let type: String?
    let aiTitle: String?
    let customTitle: String?

    private enum CodingKeys: String, CodingKey {
        case type, aiTitle, customTitle
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        type = root.nonEmptyString(forKey: .type)
        aiTitle = root.nonEmptyString(forKey: .aiTitle)
        customTitle = root.nonEmptyString(forKey: .customTitle)
    }
}
