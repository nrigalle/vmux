/// A Codex `turn_context` record: the model and folder every following request runs with.
struct CodexTurnContextRecord: Decodable, Sendable {
    let model: String?
    let cwd: String?
    let effort: String?

    private enum CodingKeys: String, CodingKey {
        case payload
    }

    private enum PayloadKeys: String, CodingKey {
        case model, cwd, effort
    }

    init(from decoder: any Decoder) throws {
        let payload = try decoder.container(keyedBy: CodingKeys.self).nestedContainer(keyedBy: PayloadKeys.self, forKey: .payload)
        model = payload.nonEmptyString(forKey: .model)
        cwd = payload.nonEmptyString(forKey: .cwd)
        effort = payload.nonEmptyString(forKey: .effort)
    }
}
