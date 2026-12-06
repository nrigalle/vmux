import Foundation

/// The parts of a Claude Code `assistant` transcript line that carry billing information.
struct ClaudeUsageRecord: Decodable, Sendable {
    let type: String?
    let timestamp: String?
    let requestID: String?
    let isSidechain: Bool
    let cwd: String?
    let gitBranch: String?
    let messageID: String?
    let model: String?
    let usage: ClaudeTokenUsage?

    private enum CodingKeys: String, CodingKey {
        case type, timestamp, requestId, isSidechain, cwd, gitBranch, message
    }

    private enum MessageKeys: String, CodingKey {
        case id, model, usage
    }

    private enum UsageKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadInputTokens = "cache_read_input_tokens"
        case cacheCreationInputTokens = "cache_creation_input_tokens"
        case cacheCreation = "cache_creation"
        case serverToolUse = "server_tool_use"
        case speed
        case inferenceGeo = "inference_geo"
    }

    private enum CacheCreationKeys: String, CodingKey {
        case ephemeral5m = "ephemeral_5m_input_tokens"
        case ephemeral1h = "ephemeral_1h_input_tokens"
    }

    private enum ServerToolKeys: String, CodingKey {
        case webSearchRequests = "web_search_requests"
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        type = root.nonEmptyString(forKey: .type)
        timestamp = root.nonEmptyString(forKey: .timestamp)
        requestID = root.nonEmptyString(forKey: .requestId)
        isSidechain = (try? root.decodeIfPresent(Bool.self, forKey: .isSidechain)) == true
        cwd = root.nonEmptyString(forKey: .cwd)
        gitBranch = root.nonEmptyString(forKey: .gitBranch)

        guard let message = try? root.nestedContainer(keyedBy: MessageKeys.self, forKey: .message) else {
            messageID = nil
            model = nil
            usage = nil
            return
        }
        messageID = message.nonEmptyString(forKey: .id)
        model = message.nonEmptyString(forKey: .model)
        guard let raw = try? message.nestedContainer(keyedBy: UsageKeys.self, forKey: .usage) else {
            usage = nil
            return
        }

        // Without a 5m/1h split every cache write is billed as a 5-minute write, the API default.
        let totalCacheWrite = raw.count(forKey: .cacheCreationInputTokens)
        var write5m = totalCacheWrite
        var write1h = 0
        if let split = try? raw.nestedContainer(keyedBy: CacheCreationKeys.self, forKey: .cacheCreation) {
            let splitWrite5m = split.count(forKey: .ephemeral5m)
            let splitWrite1h = split.count(forKey: .ephemeral1h)
            if splitWrite5m + splitWrite1h > 0 {
                write5m = splitWrite5m
                write1h = splitWrite1h
            }
        }
        let webSearches = (try? raw.nestedContainer(keyedBy: ServerToolKeys.self, forKey: .serverToolUse))?
            .count(forKey: .webSearchRequests) ?? 0

        usage = ClaudeTokenUsage(
            input: raw.count(forKey: .inputTokens),
            output: raw.count(forKey: .outputTokens),
            cacheRead: raw.count(forKey: .cacheReadInputTokens),
            cacheWrite5m: write5m,
            cacheWrite1h: write1h,
            webSearchRequests: webSearches,
            speed: Self.speed(raw.nonEmptyString(forKey: .speed)),
            inferenceGeo: Self.inferenceGeo(raw.nonEmptyString(forKey: .inferenceGeo))
        )
    }

    private static func speed(_ value: String?) -> ClaudeTokenUsage.Speed {
        switch value?.trimmingCharacters(in: .whitespaces) {
        case nil, "", "standard": return .standard
        case "fast": return .fast
        default: return .unrecognized
        }
    }

    private static func inferenceGeo(_ value: String?) -> ClaudeTokenUsage.InferenceGeo {
        switch value?.trimmingCharacters(in: .whitespaces) {
        case nil, "", "global", "not_available": return .global
        case "us": return .us
        default: return .unrecognized
        }
    }
}
