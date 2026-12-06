/// The `session_meta` record that opens a Codex rollout.
struct CodexSessionMetaRecord: Decodable, Sendable {
    let timestamp: String?
    let threadID: String?
    let createdAt: String?
    let cwd: String?
    let originator: String?
    let source: CodexSessionSource
    let parentThreadID: String?

    private enum CodingKeys: String, CodingKey {
        case timestamp, payload
    }

    private enum PayloadKeys: String, CodingKey {
        case id, timestamp, cwd, originator, source
        case parentThreadID = "parent_thread_id"
    }

    private enum SourceKeys: String, CodingKey {
        case subagent
    }

    private enum SubagentKeys: String, CodingKey {
        case threadSpawn = "thread_spawn"
    }

    private enum ThreadSpawnKeys: String, CodingKey {
        case parentThreadID = "parent_thread_id"
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = root.nonEmptyString(forKey: .timestamp)
        let payload = try root.nestedContainer(keyedBy: PayloadKeys.self, forKey: .payload)
        threadID = payload.nonEmptyString(forKey: .id)
        createdAt = payload.nonEmptyString(forKey: .timestamp)
        cwd = payload.nonEmptyString(forKey: .cwd)
        originator = payload.nonEmptyString(forKey: .originator)

        var spawnParent: String?
        if let raw = payload.nonEmptyString(forKey: .source) {
            source = CodexSessionSource(rawSource: raw)
        } else if let object = try? payload.nestedContainer(keyedBy: SourceKeys.self, forKey: .source),
                  object.contains(.subagent) {
            source = .subagent
            spawnParent = (try? object.nestedContainer(keyedBy: SubagentKeys.self, forKey: .subagent))
                .flatMap { try? $0.nestedContainer(keyedBy: ThreadSpawnKeys.self, forKey: .threadSpawn) }?
                .nonEmptyString(forKey: .parentThreadID)
        } else {
            source = .unknown
        }
        parentThreadID = payload.nonEmptyString(forKey: .parentThreadID) ?? spawnParent
    }
}
