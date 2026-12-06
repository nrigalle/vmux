import Foundation

/// Builders for Claude Code transcript and Codex rollout lines, in the compact JSON both tools write.
struct TranscriptFixtures {
    private func json(_ object: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    /// A Codex envelope with its keys in the order Codex writes them: timestamp, type, payload.
    private func codexLine(_ type: String, at timestamp: String, payload: [String: Any]) -> String {
        #"{"timestamp":"\#(timestamp)","type":"\#(type)","payload":\#(json(payload))}"#
    }

    /// A JSON value the way `JSONSerialization` writes it, fragments included.
    private func fragment(_ value: Any) -> String {
        let data = try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    /// A JSON object with its keys in the given order, as a model writes a tool's input.
    func object(_ pairs: KeyValuePairs<String, Any>) -> String {
        "{" + pairs.map { "\(fragment($0.key)):\(fragment($0.value))" }.joined(separator: ",") + "}"
    }

    /// A Claude assistant line with a text block; without `id` its response cannot be merged with another line.
    func claudeAssistant(
        id: String?,
        request: String = "req_1",
        at timestamp: String,
        model: String = "claude-opus-5-5",
        input: Int = 0,
        output: Int = 0,
        cacheRead: Int = 0,
        cacheWrite1h: Int = 0,
        sidechain: Bool = false,
        cwd: String = "/Users/me/project",
        branch: String = "main"
    ) -> String {
        var message: [String: Any] = [
            "model": model,
            "role": "assistant",
            "content": [["type": "text", "text": "ok"]],
            "usage": [
                "input_tokens": input,
                "output_tokens": output,
                "cache_read_input_tokens": cacheRead,
                "cache_creation_input_tokens": cacheWrite1h,
                "cache_creation": ["ephemeral_5m_input_tokens": 0, "ephemeral_1h_input_tokens": cacheWrite1h],
                "service_tier": "standard",
                "speed": "standard",
                "inference_geo": "not_available",
            ],
        ]
        message["id"] = id
        return json([
            "type": "assistant",
            "timestamp": timestamp,
            "requestId": request,
            "isSidechain": sidechain,
            "cwd": cwd,
            "gitBranch": branch,
            "message": message,
        ])
    }

    /// A Claude assistant line calling one tool, one content block per line as Claude Code writes them.
    /// `input` is raw JSON, so a test controls its key order; `agent` is the subagent type a subagent
    /// transcript attributes its lines to.
    func claudeToolUse(
        _ name: String,
        id: String,
        input: String,
        at timestamp: String,
        message: String = "m-tools",
        promptTokens: Int = 0,
        output: Int = 1,
        sidechain: Bool = false,
        agent: String? = nil
    ) -> String {
        var line: [String: Any] = [
            "type": "assistant",
            "timestamp": timestamp,
            "requestId": "req_\(message)",
            "isSidechain": sidechain,
            "message": [
                "id": message,
                "model": "claude-opus-5-5",
                "role": "assistant",
                "content": [["type": "tool_use", "id": id, "name": name, "input": "<input>"]],
                "usage": ["input_tokens": promptTokens, "output_tokens": output],
            ] as [String: Any],
        ]
        line["attributionAgent"] = agent
        return json(line).replacingOccurrences(of: #""<input>""#, with: input)
    }

    func claudeUser(
        _ text: String,
        at timestamp: String,
        cwd: String = "/Users/me/project",
        meta: Bool = false,
        compactSummary: Bool = false,
        sidechain: Bool = false
    ) -> String {
        var line: [String: Any] = [
            "type": "user",
            "timestamp": timestamp,
            "cwd": cwd,
            "isSidechain": sidechain,
            "message": ["role": "user", "content": text],
        ]
        if meta { line["isMeta"] = true }
        if compactSummary { line["isCompactSummary"] = true }
        return json(line)
    }

    /// A Claude user line whose message is a list of `text` blocks.
    func claudeUserBlocks(_ texts: [String], at timestamp: String) -> String {
        json([
            "type": "user",
            "timestamp": timestamp,
            "isSidechain": false,
            "message": ["role": "user", "content": texts.map { ["type": "text", "text": $0] }] as [String: Any],
        ])
    }

    /// A Claude user line answering tool call `id`.
    func claudeResult(for id: String, at timestamp: String, isError: Bool = false, sidechain: Bool = false) -> String {
        json([
            "type": "user",
            "timestamp": timestamp,
            "isSidechain": sidechain,
            "message": [
                "role": "user",
                "content": [["type": "tool_result", "tool_use_id": id, "content": isError ? "Error: it broke" : "done", "is_error": isError]],
            ] as [String: Any],
        ])
    }

    /// A Claude user line answering an `Edit`, `MultiEdit` or `Write` call, its `toolUseResult` carrying the
    /// `structuredPatch` Claude Code records: hunks given as `(oldStart, newStart, lines)`.
    func claudeEditResult(for id: String, path: String, hunks: [(oldStart: Int, newStart: Int, lines: [String])], at timestamp: String) -> String {
        json([
            "type": "user",
            "timestamp": timestamp,
            "isSidechain": false,
            "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": "The file \(path) has been updated successfully."]]] as [String: Any],
            "toolUseResult": [
                "filePath": path,
                "structuredPatch": hunks.map { hunk in
                    [
                        "oldStart": hunk.oldStart,
                        "oldLines": hunk.lines.filter { !$0.hasPrefix("+") }.count,
                        "newStart": hunk.newStart,
                        "newLines": hunk.lines.filter { !$0.hasPrefix("-") }.count,
                        "lines": hunk.lines,
                    ] as [String: Any]
                },
            ] as [String: Any],
        ])
    }

    /// A Claude user line answering a `Read` of `path` that shows `content` from `startLine`, possibly
    /// cut short by Claude Code's token cap.
    func claudeReadResult(
        for id: String,
        path: String,
        content: String,
        startLine: Int = 1,
        totalLines: Int? = nil,
        truncated: Bool = false,
        at timestamp: String
    ) -> String {
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).count
        var file: [String: Any] = ["filePath": path, "content": content, "numLines": lines, "startLine": startLine, "totalLines": totalLines ?? lines]
        if truncated { file["truncatedByTokenCap"] = true }
        return json([
            "type": "user",
            "timestamp": timestamp,
            "isSidechain": false,
            "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": "numbered"]]] as [String: Any],
            "toolUseResult": ["type": "text", "file": file] as [String: Any],
        ])
    }

    /// The `system` line Claude Code writes where it compacted the conversation.
    func claudeCompaction(at timestamp: String, sidechain: Bool = false) -> String {
        json([
            "type": "system",
            "subtype": "compact_boundary",
            "content": "Conversation compacted",
            "isSidechain": sidechain,
            "level": "info",
            "timestamp": timestamp,
            "compactMetadata": ["trigger": "auto", "preTokens": 180_000],
        ])
    }

    func claudeToolResult(at timestamp: String, bytes: Int) -> String {
        json([
            "type": "user",
            "timestamp": timestamp,
            "message": [
                "role": "user",
                "content": [["type": "tool_result", "tool_use_id": "t1", "content": String(repeating: "x", count: bytes)]],
            ] as [String: Any],
        ])
    }

    func claudeTitle(ai: String? = nil, custom: String? = nil) -> String {
        if let custom { return json(["type": "custom-title", "customTitle": custom]) }
        return json(["type": "ai-title", "aiTitle": ai ?? ""])
    }

    func codexMeta(id: String, at timestamp: String, source: Any = "cli", cwd: String = "/Users/me/project") -> String {
        codexLine("session_meta", at: timestamp, payload: ["id": id, "timestamp": timestamp, "cwd": cwd, "originator": "codex-tui", "source": source])
    }

    func codexTurn(model: String, at timestamp: String, cwd: String = "/Users/me/project") -> String {
        codexLine("turn_context", at: timestamp, payload: ["model": model, "cwd": cwd, "effort": "high"])
    }

    func codexTokens(total: (Int, Int, Int), last: (Int, Int, Int)?, at timestamp: String) -> String {
        func usage(_ value: (Int, Int, Int)) -> [String: Int] {
            ["input_tokens": value.0, "cached_input_tokens": value.1, "output_tokens": value.2, "reasoning_output_tokens": 0, "total_tokens": value.0 + value.2]
        }
        var info: [String: Any] = ["total_token_usage": usage(total), "model_context_window": 258_400]
        if let last { info["last_token_usage"] = usage(last) }
        return codexLine("event_msg", at: timestamp, payload: ["type": "token_count", "info": info])
    }

    func codexUserItem(_ text: String, at timestamp: String) -> String {
        codexLine("event_msg", at: timestamp, payload: [
            "type": "item_completed",
            "thread_id": "t",
            "item": ["type": "UserMessage", "id": "u1", "content": [["type": "text", "text": text]]] as [String: Any],
        ])
    }

    func codexLegacyUserMessage(_ text: String, at timestamp: String) -> String {
        codexLine("event_msg", at: timestamp, payload: ["type": "user_message", "message": text])
    }

    func codexCompacted(containing text: String, at timestamp: String) -> String {
        codexLine("compacted", at: timestamp, payload: ["message": "", "replacement_history": [["text": text]]])
    }

    /// A Codex function call; `arguments` is the JSON text the model wrote.
    func codexFunctionCall(_ name: String, arguments: String, callID: String, at timestamp: String) -> String {
        codexLine("response_item", at: timestamp, payload: ["type": "function_call", "name": name, "arguments": arguments, "call_id": callID])
    }

    /// A Codex freeform tool call, such as `apply_patch` or a code-mode `exec` script.
    func codexCustomToolCall(_ name: String, input: String, callID: String, at timestamp: String) -> String {
        codexLine("response_item", at: timestamp, payload: ["type": "custom_tool_call", "status": "completed", "name": name, "input": input, "call_id": callID])
    }

    /// The output Codex returned to the model for call `callID`.
    func codexCallOutput(for callID: String, output: String, at timestamp: String, custom: Bool = false, success: Bool? = nil) -> String {
        var payload: [String: Any] = ["type": custom ? "custom_tool_call_output" : "function_call_output", "call_id": callID, "output": output]
        payload["success"] = success
        return codexLine("response_item", at: timestamp, payload: payload)
    }

    /// An `item_completed` event, the record Codex 0.149 and later keep of commands, patches and MCP calls.
    func codexItem(_ item: [String: Any], at timestamp: String) -> String {
        codexEvent(["type": "item_completed", "thread_id": "t", "turn_id": "turn-1", "item": item], at: timestamp)
    }

    /// Any Codex `event_msg`.
    func codexEvent(_ payload: [String: Any], at timestamp: String) -> String {
        codexLine("event_msg", at: timestamp, payload: payload)
    }
}
