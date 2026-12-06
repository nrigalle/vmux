/// A Codex `event_msg` the dashboard reads: a completed item (a command, a file change, an MCP call or a
/// compaction, as Codex 0.149 and later record them), or the older `context_compacted` event.
///
/// Commands carry their output three times over; it is never decoded.
struct CodexItemRecord: Decodable, Sendable {
    /// One file of a `FileChange` item, as Codex applied it.
    struct FileChange: Decodable, Sendable {
        /// `add`, `update` or `delete`.
        let type: String?
        /// Text of an added or deleted file.
        let content: String?
        /// Unified diff of an update.
        let unifiedDiff: String?
        /// New path of a moved file.
        let movePath: String?

        private enum CodingKeys: String, CodingKey {
            case type, content
            case unifiedDiff = "unified_diff"
            case movePath = "move_path"
        }

        init(from decoder: any Decoder) throws {
            let change = try decoder.container(keyedBy: CodingKeys.self)
            type = change.nonEmptyString(forKey: .type)
            content = try? change.decodeIfPresent(String.self, forKey: .content)
            unifiedDiff = try? change.decodeIfPresent(String.self, forKey: .unifiedDiff)
            movePath = change.nonEmptyString(forKey: .movePath)
        }
    }

    let timestamp: String?
    /// `item_completed` or `context_compacted`.
    let eventType: String?
    /// `CommandExecution`, `FileChange`, `McpToolCall`, `ContextCompaction` and others.
    let itemType: String?
    /// Item id: the `call_id` of a call the model made itself, an id of its own for a script's call.
    let id: String?
    /// `completed`, `failed` or `declined`.
    let status: String?
    let exitCode: Int?
    /// Command line of a `CommandExecution`.
    let command: [String]
    /// Files of a `FileChange`, sorted by path.
    let changes: [(path: String, change: FileChange)]
    /// MCP server of an `McpToolCall`.
    let server: String?
    /// MCP tool of an `McpToolCall`.
    let tool: String?
    /// Arguments of an `McpToolCall`.
    let arguments: ToolInputFields

    private enum CodingKeys: String, CodingKey {
        case timestamp, payload
    }

    private enum PayloadKeys: String, CodingKey {
        case type, item
    }

    private enum ItemKeys: String, CodingKey {
        case type, id, status, command, changes, server, tool, arguments
        case exitCode = "exit_code"
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = root.nonEmptyString(forKey: .timestamp)
        let payload = try root.nestedContainer(keyedBy: PayloadKeys.self, forKey: .payload)
        eventType = payload.nonEmptyString(forKey: .type)
        let item = try? payload.nestedContainer(keyedBy: ItemKeys.self, forKey: .item)
        itemType = item?.nonEmptyString(forKey: .type)
        id = item?.nonEmptyString(forKey: .id)
        status = item?.nonEmptyString(forKey: .status)
        exitCode = try? item?.decodeIfPresent(Int.self, forKey: .exitCode)
        command = (try? item?.decodeIfPresent([String].self, forKey: .command)) ?? []
        let changes = (try? item?.decodeIfPresent([String: FileChange].self, forKey: .changes)) ?? [:]
        self.changes = changes.sorted { $0.key < $1.key }.map { (path: $0.key, change: $0.value) }
        server = item?.nonEmptyString(forKey: .server)
        tool = item?.nonEmptyString(forKey: .tool)
        arguments = (try? item?.decodeIfPresent(ToolInputFields.self, forKey: .arguments)) ?? ToolInputFields()
    }
}
