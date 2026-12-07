import Foundation

// Team unit 8 (DESIGN.md §1 "Per kind", §4 row 8; 7 Dec 2026): a team mixes agent kinds and the
// lead never has to care which kind a seat is. This file holds what differs per kind and needs
// no socket: where a kind's hooks record its sessions, which pane shim starts it, which kind a
// command runs under, how a kind's own transcript proves that it took the brief, and how a team
// hook's text reaches the model of each kind.
//
// Read, not guessed (7 Dec 2026):
// - agy 1.5.24 keeps no `-i` prompt in history.jsonl (integrate-3b F1). It writes each session's
//   steps to the transcript its hook record names (`transcriptPath`,
//   ~/.gemini/antigravity-cli/brain/<conversation>/.system_generated/logs/transcript_full.jsonl):
//   one JSON line a step, the prompt as {"type":"USER_INPUT","created_at":"<ISO, seconds>",
//   "content":"<USER_REQUEST>\n<prompt>\n</USER_REQUEST>\n..."}.
// - Codex 0.171 writes its rollout (the record's `transcriptPath`): the prompt as {"timestamp":
//   "<ISO, ms>","type":"response_item","payload":{"type":"message","role":"user","content":
//   [{"type":"input_text","text":"<prompt>"}, ...]}}.
// - agy's hooks answer the model with {"injectSteps":[{"systemMessage":{"systemMessage":"..."}}]}
//   (SessionStart, PreInvocation) and keep a turn going with {"decision":"continue","reason":"..."}
//   (Stop), per the hook contract agy 1.5.24 ships in its binary.

/// The agent kinds a team seat can be, and what differs between them.
public enum VmuxTeamKind {
    /// The kinds `cmux team open --kind` takes, in the order the usage names them.
    public static let all = ["claude", "codex", "agy"]

    /// The hook store suffix of a kind (`<suffix>-hook-sessions.json`): agy's hooks are Vmux's
    /// `antigravity` agent. Nil for an unknown kind.
    public static func hookStore(_ kind: String) -> String? {
        switch kind {
        case "claude": "claude"
        case "codex": "codex"
        case "agy": "antigravity"
        default: nil
        }
    }

    /// The pane variable naming the kind's wrapper shim, which every seat starts through so
    /// Vmux tracks it.
    public static func shimVariable(_ kind: String) -> String? {
        switch kind {
        case "claude": "CMUX_CLAUDE_WRAPPER_SHIM"
        case "codex": "CMUX_CODEX_WRAPPER_SHIM"
        case "agy": "CMUX_AGY_WRAPPER_SHIM"
        default: nil
        }
    }

    /// The agent kind a command runs under, from its environment: the nearest Vmux wrapper's
    /// `CMUX_AGENT_LAUNCH_KIND` (Claude's wrapper writes `claude`, Codex's `codex`, agy's
    /// `antigravity`), else Claude Code's own `CLAUDECODE=1`; nil in a bare shell. O(1).
    public static func of(environment: [String: String]) -> String? {
        switch environment["CMUX_AGENT_LAUNCH_KIND"] {
        case "claude", "claudeTeams": return "claude"
        case "codex": return "codex"
        case "antigravity": return "agy"
        default: return environment["CLAUDECODE"] == "1" ? "claude" : nil
        }
    }

    // MARK: Brief evidence in the kind's own transcript

    /// Whether agy's session transcript lines hold `prompt` as a user input taken at or after
    /// `since` (epoch seconds; agy writes whole seconds, so the second of `since` counts).
    /// Only the exact prompt inside `<USER_REQUEST>` counts. O(lines).
    public static func agyTranscriptHolds(prompt: String, since: Double, lines: [String]) -> Bool {
        let wrapped = "<USER_REQUEST>\n" + prompt + "\n</USER_REQUEST>"
        return lines.contains { line in
            guard let row = object(line), row["type"] as? String == "USER_INPUT",
                  let content = row["content"] as? String, content.hasPrefix(wrapped),
                  let taken = (row["created_at"] as? String).flatMap(epoch) else { return false }
            return taken >= since.rounded(.down)
        }
    }

    /// Whether a Codex rollout's lines hold `prompt` as a user message at or after `since`
    /// (epoch seconds): a `response_item` user message with an `input_text` equal to the prompt
    /// (surrounding white space aside), or an `event_msg` `user_message` with it. O(lines).
    public static func codexRolloutHolds(prompt: String, since: Double, lines: [String]) -> Bool {
        let wanted = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return lines.contains { line in
            guard let row = object(line), let payload = row["payload"] as? [String: Any],
                  let taken = (row["timestamp"] as? String).flatMap(epoch), taken >= since.rounded(.down) else { return false }
            switch (row["type"] as? String, payload["type"] as? String) {
            case ("response_item", "message"):
                guard payload["role"] as? String == "user" else { return false }
                let texts = (payload["content"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "input_text" ? $0["text"] as? String : nil }
                return texts.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines) == wanted }
            case ("event_msg", "user_message"):
                return (payload["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == wanted
            default:
                return false
            }
        }
    }

    // MARK: Team hook text per kind

    /// A team hook's answer for a kind. Claude and Codex read Claude's hook JSON as it is
    /// (`hookSpecificOutput.additionalContext`); agy gets the same text as one injected system
    /// message. `{}` stays `{}`. O(answer).
    public static func hookAnswer(_ claudeAnswer: String, kind: String) -> String {
        guard kind == "agy" else { return claudeAnswer }
        guard let row = object(claudeAnswer), let output = row["hookSpecificOutput"] as? [String: Any],
              let text = output["additionalContext"] as? String, !text.isEmpty else { return VmuxTeamHook.empty }
        return agyInject(text) ?? VmuxTeamHook.empty
    }

    /// agy's hook answer that hands `text` to its model as one system message (SessionStart,
    /// PreInvocation); nil when it cannot be encoded.
    public static func agyInject(_ text: String) -> String? {
        encode(["injectSteps": [["systemMessage": ["systemMessage": text]]]])
    }

    /// agy's Stop answer that keeps the turn going with `text` (orders that came while it
    /// worked); nil when it cannot be encoded.
    public static func agyContinue(_ text: String) -> String? {
        encode(["decision": "continue", "reason": text])
    }

    /// Whether an agy PreInvocation is the first model call of its turn: agy fires the hook
    /// before every model call (AGY-SEAT, 6 Dec 2026) and numbers them in `invocationNum`, which
    /// protojson leaves out when it is 0. A once-a-prompt line (the lead's plan line, A1) rides
    /// only the first.
    public static func agyFirstInvocation(_ input: [String: Any]) -> Bool {
        ((input["invocationNum"] as? NSNumber)?.intValue ?? 0) == 0
    }

    // MARK: Helpers

    static func object(_ line: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }

    static func encode(_ value: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Epoch seconds of an ISO 8601 time, with or without fractional seconds.
    static func epoch(_ text: String) -> Double? {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (fractional.date(from: text) ?? plain.date(from: text))?.timeIntervalSince1970
    }
}
