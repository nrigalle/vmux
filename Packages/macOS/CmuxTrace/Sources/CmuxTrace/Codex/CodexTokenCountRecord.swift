/// A Codex `event_msg` / `token_count` record: the thread's running total and the latest request.
struct CodexTokenCountRecord: Decodable, Sendable {
    let timestamp: String?
    /// Cumulative usage of the thread, nil when the record carries no `info`.
    let total: OpenAITokenUsage?
    /// Usage of the request that produced this record.
    let last: OpenAITokenUsage?

    private enum CodingKeys: String, CodingKey {
        case timestamp, payload
    }

    private enum PayloadKeys: String, CodingKey {
        case type, info
    }

    private enum InfoKeys: String, CodingKey {
        case total = "total_token_usage"
        case last = "last_token_usage"
    }

    private enum UsageKeys: String, CodingKey {
        case input = "input_tokens"
        case cachedInput = "cached_input_tokens"
        case output = "output_tokens"
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = root.nonEmptyString(forKey: .timestamp)
        let payload = try root.nestedContainer(keyedBy: PayloadKeys.self, forKey: .payload)
        guard payload.nonEmptyString(forKey: .type) == "token_count",
              let info = try? payload.nestedContainer(keyedBy: InfoKeys.self, forKey: .info)
        else {
            total = nil
            last = nil
            return
        }
        total = Self.usage(in: info, forKey: .total)
        last = Self.usage(in: info, forKey: .last)
    }

    private static func usage(in info: KeyedDecodingContainer<InfoKeys>, forKey key: InfoKeys) -> OpenAITokenUsage? {
        guard let counts = try? info.nestedContainer(keyedBy: UsageKeys.self, forKey: key) else { return nil }
        return OpenAITokenUsage(
            input: counts.count(forKey: .input),
            cachedInput: counts.count(forKey: .cachedInput),
            output: counts.count(forKey: .output)
        )
    }
}
