/// The parts of a Claude Code `user` or `system` line the session dashboard reads: typed text, tool
/// results, whole-file reads and compaction markers.
struct ClaudeTimelineRecord: Decodable, Sendable {
    /// A `tool_result` block: the call it answers and whether that call failed.
    struct ToolResult: Sendable {
        let toolUseID: String
        let isError: Bool
    }

    /// A file a `Read` result shows from its first line to its last.
    struct FileRead: Sendable {
        let path: String
        let content: String
    }

    let type: String?
    /// `compact_boundary` on the `system` line Claude Code writes where it compacted the conversation.
    let subtype: String?
    let timestamp: String?
    let isSidechain: Bool
    /// Whether Claude Code wrote the text in the user's role, such as a skill's instructions.
    let isMeta: Bool
    /// Whether the text is the summary a compaction left in place of the conversation.
    let isCompactSummary: Bool
    /// The message's text: its string content, or each of its `text` blocks.
    let texts: [String]
    let toolResults: [ToolResult]
    /// The file of a `Read` result covering all of it, nil for partial and non-text reads.
    let fileRead: FileRead?
    /// Text of a `system` line, such as `Conversation compacted`.
    let systemText: String?

    private enum CodingKeys: String, CodingKey {
        case type, subtype, timestamp, isSidechain, isMeta, isCompactSummary, message, content, toolUseResult
    }

    private enum MessageKeys: String, CodingKey {
        case content
    }

    private enum ResultKeys: String, CodingKey {
        case file
    }

    private enum FileKeys: String, CodingKey {
        case filePath, content, numLines, totalLines, truncatedByTokenCap
    }

    private struct Block: Decodable {
        let type: String?
        let text: String?
        let toolUseID: String?
        let isError: Bool

        private enum CodingKeys: String, CodingKey {
            case type, text
            case toolUseID = "tool_use_id"
            case isError = "is_error"
        }

        init(from decoder: any Decoder) throws {
            let block = try decoder.container(keyedBy: CodingKeys.self)
            type = block.nonEmptyString(forKey: .type)
            text = block.nonEmptyString(forKey: .text)
            toolUseID = block.nonEmptyString(forKey: .toolUseID)
            isError = (try? block.decodeIfPresent(Bool.self, forKey: .isError)) == true
        }
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        type = root.nonEmptyString(forKey: .type)
        subtype = root.nonEmptyString(forKey: .subtype)
        timestamp = root.nonEmptyString(forKey: .timestamp)
        isSidechain = (try? root.decodeIfPresent(Bool.self, forKey: .isSidechain)) == true
        isMeta = (try? root.decodeIfPresent(Bool.self, forKey: .isMeta)) == true
        isCompactSummary = (try? root.decodeIfPresent(Bool.self, forKey: .isCompactSummary)) == true
        systemText = root.nonEmptyString(forKey: .content)
        fileRead = Self.wholeFileRead(in: root)

        let message = try? root.nestedContainer(keyedBy: MessageKeys.self, forKey: .message)
        if let text = message?.nonEmptyString(forKey: .content) {
            texts = [text]
            toolResults = []
            return
        }
        let blocks = (try? message?.decode([Block].self, forKey: .content)) ?? []
        texts = blocks.compactMap { $0.type == "text" ? $0.text : nil }
        toolResults = blocks.compactMap { block in
            guard block.type == "tool_result", let id = block.toolUseID else { return nil }
            return ToolResult(toolUseID: id, isError: block.isError)
        }
    }

    /// The `toolUseResult.file` of a `Read` that returned every line of the file, in full.
    private static func wholeFileRead(in root: KeyedDecodingContainer<CodingKeys>) -> FileRead? {
        guard let result = try? root.nestedContainer(keyedBy: ResultKeys.self, forKey: .toolUseResult),
              let file = try? result.nestedContainer(keyedBy: FileKeys.self, forKey: .file),
              let path = file.nonEmptyString(forKey: .filePath),
              let content = try? file.decode(String.self, forKey: .content),
              (try? file.decodeIfPresent(Bool.self, forKey: .truncatedByTokenCap)) != true,
              file.count(forKey: .numLines) == file.count(forKey: .totalLines)
        else { return nil }
        return FileRead(path: path, content: content)
    }
}
