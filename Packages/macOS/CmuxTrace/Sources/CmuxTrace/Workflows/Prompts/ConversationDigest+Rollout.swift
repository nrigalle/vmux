/// Digesting a Codex rollout, whose conversation is spread among events, contexts and snapshots.
extension ConversationDigest {
    /// The digest of rollout lines, oldest first, in the shape of a Claude transcript's digest.
    ///
    /// Only the conversation is kept: the person's prompts (`user_message` events, so the context
    /// Codex injects as user messages is left out), the agent's messages, its tool calls and their
    /// outputs, cut to the same lengths. In code mode (Codex 0.149+) the one `exec` call is a script
    /// whose commands, file changes and MCP calls are recorded as `item_completed` events: those are
    /// kept and the script left out. Selecting before counting keeps Codex's many other records from
    /// crowding the ``maxLines`` kept.
    public func digest(ofRollout lines: [String]) -> String {
        let entries = lines.compactMap(rolloutEntry).suffix(Self.maxLines)
        let joined = entries.joined(separator: "\n")
        return joined.utf16Length > Self.maxCharacters ? joined.utf16Suffix(Self.maxCharacters) : joined
    }

    /// The digest entry of one rollout line, nil for a line that is not part of the conversation.
    private func rolloutEntry(_ line: String) -> String? {
        guard line.contains("\"payload\""), let record = (try? parser.parse(line))?.objectValue,
              let payload = record.object("payload") else { return nil }
        switch (record.string("type"), payload.string("type")) {
        case ("event_msg", "user_message"):
            guard let message = payload.string("message"), !message.isJavaScriptBlank else { return nil }
            return "user: \(message.utf16Prefix(Self.maxEntryCharacters))"
        case ("response_item", "message"):
            guard payload.string("role") == "assistant" else { return nil }
            let text = (payload.array("content") ?? []).compactMap { $0.objectValue?.string("text") }.joined(separator: "\n")
            return text.isJavaScriptBlank ? nil : "assistant: \(text.utf16Prefix(Self.maxEntryCharacters))"
        case ("response_item", "function_call"):
            return "assistant: [tool: \(payload.string("name") ?? "tool") \((payload.string("arguments") ?? "").utf16Prefix(200))]"
        case ("response_item", "custom_tool_call"):
            guard let name = payload.string("name"), name != "exec" else { return nil }
            return "assistant: [tool: \(name) \((payload.string("input") ?? "").utf16Prefix(200))]"
        case ("event_msg", "item_completed"):
            return payload.object("item").flatMap(completedItemEntry)
        case ("response_item", "function_call_output"), ("response_item", "custom_tool_call_output"):
            return "tool: [tool result: \(outputText(payload["output"]).utf16Prefix(300))]"
        default:
            return nil
        }
    }

    /// A code-mode operation: the command and its exit code, the files changed, or the MCP tool called.
    private func completedItemEntry(_ item: JSONObject) -> String? {
        switch item.string("type") {
        case "CommandExecution":
            let parsed = item.array("parsed_cmd")?.compactMap { $0.objectValue?.string("cmd") }.joined(separator: " && ")
            let command = parsed.flatMap { $0.isEmpty ? nil : $0 } ?? (item.array("command") ?? []).compactMap(\.stringValue).last ?? ""
            let exit = item["exit_code"].map { javaScriptString($0) } ?? "?"
            return "tool: [command: \(command.utf16Prefix(200)) exit \(exit)]"
        case "FileChange":
            let paths = item.object("changes").map { $0.keys.sorted() } ?? []
            return paths.isEmpty ? nil : "tool: [edited: \(paths.joined(separator: ", ").utf16Prefix(300))]"
        case "McpToolCall":
            let arguments = item["arguments"].map { writer.string(from: $0) } ?? ""
            return "tool: [tool: \(item.string("server") ?? "mcp").\(item.string("tool") ?? "tool") \(arguments.utf16Prefix(200))]"
        default:
            return nil
        }
    }

    /// A tool output's text: the string itself, the texts of its content items, or its JSON.
    private func outputText(_ output: JSONValue?) -> String {
        guard let output else { return "" }
        if let text = output.stringValue { return text }
        if let items = output.arrayValue {
            return items.compactMap { $0.objectValue?.string("text") }.joined(separator: "\n")
        }
        if let content = output.objectValue?.string("content") { return content }
        return writer.string(from: output)
    }
}
