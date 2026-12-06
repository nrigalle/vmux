import Foundation

// Vmux install A (16 Nov 2026): what a Claude transcript proves about a session, read from its
// own records. Pure: the callers pass the transcript lines (``ClaudeUsageReader/tailLines``).
//
// Record shapes, seen in Claude Code 2.1.325 transcripts (14 to 16 Nov 2026):
// - a typed prompt: `{"type":"user","message":{"content":"continue"}}` (content may also be a
//   list of blocks; tool results are `user` records whose blocks are `tool_result`);
// - a local command such as `/model`: `user` records whose text starts with `<command-name>`,
//   `<local-command-stdout>` or `<local-command-caveat>` (the caveat one has `isMeta`);
//   `/model` answers "<local-command-stdout>Set model to `Opus 5.5` and saved as your default
//   for new sessions</local-command-stdout>";
// - a prompt typed during a turn: `{"type":"queue-operation","operation":"enqueue","content":
//   "<text>"}`, then an `attachment` record of type `queued_command` whose `prompt` is the text;
// - a reply: `{"type":"assistant","message":{"model":"claude-opus-5-5"}}`; an API error reply
//   has `isApiErrorMessage` and the model `<synthetic>`.
// Every record carries an ISO 8601 `timestamp` (UTC); times here are seconds since 1970.

/// One real reply of a session: its full model id and when it was written.
public struct ClaudeReply: Equatable, Sendable {
    /// The model id the reply came from, for example `claude-opus-5-5`.
    public var model: String
    /// When the record was written, seconds since 1970; nil without a timestamp.
    public var at: Double?

    /// Creates a reply from explicit values.
    public init(model: String, at: Double?) {
        self.model = model
        self.at = at
    }

    /// The model family (`fable`, `opus`...): the word after `claude-`.
    public var family: String? { ClaudeTranscriptEvidence.family(of: model) }
}

/// What a typed message left in the target's transcript (item 7, verified submit).
public enum ClaudeSubmitEvidence: Equatable, Sendable {
    /// A user record holds the text: the prompt was sent.
    case sent
    /// The text was queued behind a running turn (`queue-operation` or `queued_command`).
    case queued
    /// A new prompt was written after the send, but its text is not the text typed (a chunk
    /// may have been lost on the way).
    case differs
    /// Nothing yet.
    case none
}

/// Reads session facts out of transcript lines.
public enum ClaudeTranscriptEvidence {
    /// Slack on record times, seconds: Claude stamps a typed prompt with the time it was typed,
    /// which can be a little before the caller took its own start time.
    public static let clockSlack: Double = 2

    /// The family of a model id (`claude-fable-5-2` gives `fable`); nil for any other text.
    public static func family(of model: String) -> String? {
        guard model.hasPrefix("claude-") else { return nil }
        let parts = model.split(separator: "-")
        return parts.count > 1 ? String(parts[1]) : nil
    }

    /// Whether a model id is safe to pass as one `--model` word: `claude-` then letters,
    /// digits, dots, dashes and brackets only (`claude-opus-5-5[1m]`).
    public static func isPlainModelID(_ model: String) -> Bool {
        model.hasPrefix("claude-") && model.count <= 64
            && model.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-._[]".unicodeScalars.contains($0) }
            && model.unicodeScalars.allSatisfy(\.isASCII)
    }

    /// The session's last real main-thread reply (not an API error), or nil.
    public static func lastReply(transcriptLines lines: [String]) -> ClaudeReply? {
        for line in lines.reversed() where line.contains("\"assistant\"") {
            if let reply = reply(in: line) { return reply }
        }
        return nil
    }

    /// The first real main-thread reply written after `since`, or nil.
    public static func firstReply(after since: Double, transcriptLines lines: [String]) -> ClaudeReply? {
        var found: ClaudeReply?
        for line in lines.reversed() where line.contains("\"assistant\"") {
            guard let reply = reply(in: line), let at = reply.at else { continue }
            if at < since { break }
            found = reply
        }
        return found
    }

    /// Whether a `/model` switch to `family` was confirmed after `since`: the command's output
    /// "Set model to" naming that family (case-insensitive). "Kept model as" does not count.
    public static func modelSwitchConfirmed(to family: String, after since: Double, transcriptLines lines: [String]) -> Bool {
        for line in lines.reversed() where line.contains("Set model to") {
            guard let record = object(line), record["type"] as? String == "user", record["isSidechain"] as? Bool != true,
                  (time(of: record) ?? since) >= since - clockSlack else { continue }
            let text = texts(of: record).joined(separator: " ")
            guard let range = text.range(of: "Set model to") else { continue }
            let rest = text[range.upperBound...].prefix(80).lowercased()
            if rest.contains(family.lowercased()) { return true }
        }
        return false
    }

    /// Whether the session ran a turn after `since`: a real prompt (typed, queued and taken,
    /// or a task notification) or a real reply, on the main thread. Hook, system, attachment,
    /// local command and API error records do not count: a parked session at its limit writes
    /// only those (16 Nov 2026, 12:45: seven team seats resumed on Opus were still listed
    /// as parked, with a wake that would have restarted them).
    public static func ranTurn(after since: Double, transcriptLines lines: [String]) -> Bool {
        for line in lines.reversed() {
            guard line.contains("\"user\"") || line.contains("\"assistant\""), let record = object(line),
                  record["isSidechain"] as? Bool != true, let at = time(of: record) else { continue }
            if at <= since { return false }
            switch record["type"] as? String {
            case "assistant":
                if record["isApiErrorMessage"] as? Bool != true { return true }
            case "user":
                if isPrompt(record) { return true }
            default:
                continue
            }
        }
        return false
    }

    /// What `text`, typed into a session at `since`, left in its transcript. A user prompt
    /// holding the text wins over a queue entry; a prompt written after `since` without it is
    /// ``ClaudeSubmitEvidence/differs``. Text is compared with every run of whitespace and
    /// control characters folded to one space (the paste path turns control bytes into spaces).
    public static func submitEvidence(text: String, since: Double, transcriptLines lines: [String]) -> ClaudeSubmitEvidence {
        // A trailing backslash is Claude Code's line continuation: it keeps the text in the
        // prompt and is dropped from the sent prompt (16 Nov 2026, scratch seat C).
        var body = Substring(text)
        while body.last.map({ $0 == "\\" || $0.isWhitespace }) == true { body = body.dropLast() }
        let wanted = folded(String(body))
        guard !wanted.isEmpty else { return .none }
        // A slash command or a shell command leaves its own record, never a prompt (fix round 1,
        // P1-1): `/model x` gives "<command-name>/model</command-name>...<command-args>x", and
        // `!ls` gives "<bash-input>ls</bash-input>" (seat cb18e32d, 15 Nov 2026, 17:17:28).
        if wanted.hasPrefix("/"), let name = wanted.split(separator: " ").first {
            return commandEvidence(marker: "<command-name>\(name)</command-name>", queuedText: wanted, since: since, transcriptLines: lines)
        }
        if wanted.hasPrefix("!") {
            let command = folded(String(wanted.dropFirst()))
            return commandEvidence(marker: "<bash-input>", containing: command, queuedText: wanted, since: since, transcriptLines: lines)
        }
        var queued = false
        var other = false
        for line in lines.reversed() {
            guard let record = object(line), record["isSidechain"] as? Bool != true else { continue }
            if let at = time(of: record), at < since - clockSlack { break }
            switch record["type"] as? String {
            case "user":
                guard isPrompt(record) else { continue }
                if folded(texts(of: record).joined(separator: " ")).contains(wanted) { return .sent }
                other = true
            case "queue-operation":
                if record["operation"] as? String == "enqueue", let content = record["content"] as? String,
                   folded(content).contains(wanted) { queued = true }
            case "attachment":
                if let attachment = record["attachment"] as? [String: Any], attachment["type"] as? String == "queued_command",
                   let prompt = attachment["prompt"] as? String, folded(prompt).contains(wanted) { queued = true }
            default:
                continue
            }
        }
        if queued { return .queued }
        return other ? .differs : .none
    }

    /// Whether a text is a Claude Code command rather than a prompt: a slash command or skill
    /// (`/model x`), or a shell command (`!ls`). Such a text leaves no prompt record, and some
    /// leave none at all (`/exit` ends the session, `/clear` starts a new transcript).
    public static func isCommand(_ text: String) -> Bool {
        let start = text.drop { $0.isWhitespace }
        return start.hasPrefix("/") || start.hasPrefix("!")
    }

    /// Whether a transcript holds a real prompt yet (fix round 1, point 8: a session with none
    /// takes the transcript proof by default, as a brief to a new seat is the message least
    /// to be lost).
    public static func hasPrompt(transcriptLines lines: [String]) -> Bool {
        lines.contains { line in
            guard line.contains("\"user\""), let record = object(line), record["isSidechain"] as? Bool != true else { return false }
            return isPrompt(record)
        }
    }

    /// The proof of a slash or shell command: a main-thread `user` record written after `since`
    /// whose text holds `marker` (and `containing`, folded, when given), or the command queued
    /// behind a running turn. Nil records never make it `.differs`: other prompts may arrive.
    static func commandEvidence(marker: String, containing: String? = nil, queuedText: String, since: Double, transcriptLines lines: [String]) -> ClaudeSubmitEvidence {
        for line in lines.reversed() {
            guard line.contains(marker) || line.contains("queue-operation"), let record = object(line),
                  record["isSidechain"] as? Bool != true else { continue }
            if let at = time(of: record), at < since - clockSlack { break }
            if record["type"] as? String == "queue-operation", record["operation"] as? String == "enqueue",
               let content = record["content"] as? String, folded(content).contains(queuedText) { return .queued }
            guard record["type"] as? String == "user" else { continue }
            let text = texts(of: record).joined(separator: " ")
            guard text.contains(marker) else { continue }
            if let containing, !folded(text).contains(containing) { continue }
            return .sent
        }
        return .none
    }

    // MARK: Helpers

    /// The reply of one line when it is a real main-thread reply with a `claude-` model.
    static func reply(in line: String) -> ClaudeReply? {
        guard let record = object(line), record["type"] as? String == "assistant", record["isSidechain"] as? Bool != true,
              record["isApiErrorMessage"] as? Bool != true,
              let model = (record["message"] as? [String: Any])?["model"] as? String, model.hasPrefix("claude-") else { return nil }
        return ClaudeReply(model: model, at: time(of: record))
    }

    /// Whether a `user` record is a prompt: not meta, not a tool result, not a local command.
    static func isPrompt(_ record: [String: Any]) -> Bool {
        guard record["type"] as? String == "user", record["isMeta"] as? Bool != true else { return false }
        if let blocks = (record["message"] as? [String: Any])?["content"] as? [[String: Any]],
           blocks.contains(where: { $0["type"] as? String == "tool_result" }) { return false }
        let text = texts(of: record).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        return !["<command-name>", "<local-command-stdout>", "<local-command-stderr>", "<local-command-caveat>"].contains { text.hasPrefix($0) }
    }

    /// The text of a record's message: its string content, or its text blocks.
    static func texts(of record: [String: Any]) -> [String] {
        guard let message = record["message"] as? [String: Any] else { return [] }
        if let text = message["content"] as? String { return [text] }
        let blocks = message["content"] as? [[String: Any]] ?? []
        return blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
    }

    /// Text with every run of whitespace or control characters folded to one space, trimmed.
    static func folded(_ text: String) -> String {
        var out = ""
        var pendingSpace = false
        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) || CharacterSet.controlCharacters.contains(scalar) {
                pendingSpace = !out.isEmpty
                continue
            }
            if pendingSpace { out.append(" ") }
            pendingSpace = false
            out.unicodeScalars.append(scalar)
        }
        return out
    }

    /// A record's time, seconds since 1970.
    static func time(of record: [String: Any]) -> Double? {
        (record["timestamp"] as? String).flatMap(ClaudeUsageReader.epochSeconds(iso:))
    }

    private static func object(_ line: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }
}

/// Whether a session's own background work must keep it where it is (item 5). A move restarts
/// the Claude process, which ends its background shells, monitors and session crons
/// (15 Nov 2026, 00:59: four seats lost theirs to a precautionary move).
public enum ClaudeBackgroundWork {
    /// One background task of a `Stop` payload, cut to what is kept (no command text: it may
    /// hold a secret, and install A needs only the count).
    public struct Task: Codable, Equatable, Sendable {
        public var id: String?
        /// `shell`, `subagent`, `monitor`, `workflow`...
        public var type: String?
        /// `running`, `completed`...
        public var status: String?
        /// Claude's short description, at most ``maximumDescription`` characters.
        public var description: String?

        /// Creates a task from explicit values.
        public init(id: String?, type: String?, status: String?, description: String?) {
            self.id = id
            self.type = type
            self.status = status
            self.description = description
        }
    }

    /// One session cron or scheduled wake-up of a `Stop` payload.
    public struct Cron: Codable, Equatable, Sendable {
        public var id: String?
        public var schedule: String?

        /// Creates a cron from explicit values.
        public init(id: String?, schedule: String?) {
            self.id = id
            self.schedule = schedule
        }
    }

    /// Most entries kept per list, and longest description kept.
    public static let maximumEntries = 32
    public static let maximumDescription = 160

    /// The tasks of a `Stop` payload's `background_tasks`, bounded; nil when the key is absent.
    public static func tasks(fromPayload object: [String: Any]?) -> [Task]? {
        guard let list = object?["background_tasks"] as? [[String: Any]] else { return nil }
        return list.prefix(maximumEntries).map { entry in
            Task(id: string(entry["id"]), type: string(entry["type"]), status: string(entry["status"]),
                 description: string(entry["description"]).map { String($0.prefix(maximumDescription)) })
        }
    }

    /// The crons of a `Stop` payload's `session_crons`, bounded; nil when the key is absent.
    public static func crons(fromPayload object: [String: Any]?) -> [Cron]? {
        guard let list = object?["session_crons"] as? [Any] else { return nil }
        return list.prefix(maximumEntries).map { entry in
            let fields = entry as? [String: Any]
            return Cron(id: string(fields?["id"]), schedule: string(fields?["schedule"]) ?? string(fields?["cron"]))
        }
    }

    /// Why a drain must skip the session, or nil when it may move. The stored lists decide when
    /// they exist (a task still `running`, the rule the hook's own pending flag uses, or any
    /// cron); before the session's first `Stop` under a CLI that stores them, the two flags
    /// stored today decide.
    public static func drainBlocker(tasks: [Task]?, crons: [Cron]?, hadPendingWork: Bool?, hadCrons: Bool?) -> String? {
        if let tasks, let live = tasks.first(where: { ($0.status ?? "running").lowercased() == "running" }) {
            return "background \(live.type ?? "task") running"
        }
        if let crons, !crons.isEmpty { return "session cron" }
        if tasks == nil, hadPendingWork == true { return "background work at its last stop" }
        if crons == nil, hadCrons == true { return "session cron at its last stop" }
        return nil
    }

    private static func string(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }
}
