import Foundation

// Team MCP server (DESIGN.md §1 "MCP server", §4 unit 6): the seven team_* tools that
// `cmux team mcp` serves over stdio. Each tool IS its CLI verb: a call becomes the words of one
// `cmux team <verb>` run (two or more only for team_status with acks), and the CLI's own code
// judges, gates, refuses and writes. Nothing here re-implements a verb, so a refusal, a gate or
// a later unit's change reaches the tools with no edit here. A verb another unit has not built
// yet answers its own refusal by name (ask, ack: "not built yet (unit N ...)").
// team_send's kind goes to `send --kind K` (unit 2), so an order, a block or a STOP keeps what
// it means; with no kind given, `send` picks it (an order to the caller's own helper).
// Pure: tool definitions, argument -> words, the JSON-RPC exchange and the result text. The
// CLI (CLI/CMUXCLI+VmuxTeamMCP.swift) runs the processes. Every descriptive text of the tool
// list, the server's instructions included, stays within 3,500 UTF-8 bytes (DESIGN.md §1),
// what every session that attaches the server pays in tokens.

/// The team tools: definitions, and what each call runs.
public enum VmuxTeamMCP {
    /// The server's name, as the wrappers attach it (`vmux_team`).
    public static let serverName = "vmux_team"
    /// Protocol versions this server speaks, newest first; `initialize` echoes the client's own
    /// when listed (stdio, newline-delimited JSON-RPC 2.0, tools only).
    public static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    /// The longest `team_wait`, in seconds (DESIGN.md §1: `timeout_s <= 600`). Each client's own
    /// cut of one tool call must be longer (unit 8, FOLLOWUPS): Codex's wrapper sets
    /// `mcp_servers.vmux_team.tool_timeout_sec=660`; Claude Code ran a 90 s wait live (unit 6)
    /// and its wrapper sets no cut; agy gets no team MCP server (only `agy mcp add`, which writes
    /// the person's global config), so its seats run `cmux team wait` as a command.
    public static let waitCap = 600
    /// Budget of every descriptive text together, UTF-8 bytes (DESIGN.md §1).
    public static let descriptionBudget = 3_500

    /// What the client is told at `initialize`: how to read every tool's answer.
    public static let instructions = "Vmux team tools. Each runs `cmux team <verb>` from this pane and returns its output. "
        + "[exit 2] means refused by name, nothing written; [exit 3] a check-in. "
        + "Helpers do the work; you decide and check. A result counts only with its proof. "
        + "Asked to take over a team whose lead quit: run `cmux team adopt` in this pane; it makes you lead and prints plan and board."

    /// One `cmux team` run of a tool call: its words after `team`. `planText`, when set, is
    /// written to a private file whose path is added as the last word (`plan set` reads a file).
    public struct Run: Equatable, Sendable {
        public var words: [String]
        public var planText: String?

        /// A run of `cmux team` with these words.
        public init(_ words: [String], planText: String? = nil) {
            self.words = words
            self.planText = planText
        }
    }

    /// A call refused before any run: the line the model reads, nothing written.
    public struct Refusal: Error, Equatable, Sendable {
        public var text: String
    }

    // MARK: Tool list

    /// The seven tools, as `tools/list` gives them. Computed: `[String: Any]` is not Sendable.
    public static var tools: [[String: Any]] {
        [
            tool("team_open", "Open a helper seat in a new pane of your team (cmux team open). Your first open makes this pane the lead. Refused under the disk or memory floor, without a brief, or on a name already open.", [
                "name": text("Seat name: capitals, digits, dashes (HELPER-1)"),
                "brief": text("Path of the brief file the helper starts from"),
                "kind": choice(["claude", "codex", "agy"], "Agent kind", fallback: "claude"),
                "model": text("Model, e.g. opus or haiku"),
                "cwd": text("Helper's work folder (default: this one)"),
            ], required: ["name", "brief"]),
            tool("team_send", "Send one line to a seat (cmux team send); it reaches the seat by itself, never type into a pane. kind ask asks your parent once (cmux team ask).", [
                "to": text("Seat name, lead or parent"),
                "text": text("One line"),
                "kind": choice(["note", "order", "ask", "blocked", "stop"], "Message kind", fallback: "note"),
            ], required: ["to", "text"]),
            tool("team_task", "Move a unit in the team ledger (cmux team ledger). add opens it (owner builds, you check); stage needs the exact hash and a proof file; clear or hold judges that hash; a builder never clears its own unit.", [
                "action": choice(["add", "start", "stage", "clear", "hold", "drop"], "What to do", fallback: nil),
                "unit": text("Unit name, lower case (build-6)"),
                "owner": text("Seat that builds it (add)"),
                "hash": text("Exact hash (stage, clear, hold)"),
                "proof": text("Proof file path"),
                "note": text("Free words"),
                "after": text("Units it waits for, comma-separated (add)"),
            ], required: ["action", "unit"]),
            tool("team_status", "The team board (cmux team status): seats, states, open units, what needs you. ack answers digest keys so their wakes stop (cmux team ack).", [
                "seat": text("Only this seat"),
                "since": text("Only what changed since this cursor"),
                "ack": ["type": "array", "items": ["type": "string"], "description": "Digest keys to acknowledge"] as [String: Any],
            ], required: []),
            tool("team_wait", "Block until a child seat has news (cmux team wait): NEWS when one ends its turn, MAIL when a line reaches you, CHECK-IN at the timeout. Use it instead of polling.", [
                "on": text("any, all, or one seat name (default any)"),
                "timeout_s": ["type": "integer", "minimum": 1, "maximum": waitCap, "description": "At most 600 (default)"] as [String: Any],
            ], required: []),
            tool("team_plan", "The team plan (cmux team plan): read it (no argument), replace it (text; lead only; line 1 is the head, steps are '- [ ]' lines) or tick step N.", [
                "text": text("The new plan"),
                "step": ["type": "integer", "minimum": 1, "description": "Step to tick"] as [String: Any],
            ], required: []),
            tool("team_close", "Close a seat you opened (cmux team close). Refused without its HANDOFF.md, with unread orders or an open unit; force passes those checks, logged.", [
                "name": text("Seat name"),
                "force": ["type": "boolean", "description": "Close anyway (opener only)"] as [String: Any],
            ], required: ["name"]),
        ]
    }

    /// The tool names, in list order.
    public static var toolNames: [String] { tools.compactMap { $0["name"] as? String } }

    /// Every descriptive text of the list and the instructions, the budgeted part.
    public static var descriptionBytes: Int {
        var total = instructions.utf8.count
        for entry in tools {
            total += (entry["description"] as? String)?.utf8.count ?? 0
            let schema = entry["inputSchema"] as? [String: Any] ?? [:]
            for case let property as [String: Any] in (schema["properties"] as? [String: Any] ?? [:]).values {
                total += (property["description"] as? String)?.utf8.count ?? 0
            }
        }
        return total
    }

    /// One tool definition with an object schema.
    private static func tool(_ name: String, _ description: String, _ properties: [String: Any], required: [String]) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        return ["name": name, "description": description, "inputSchema": schema]
    }

    /// A string property.
    private static func text(_ description: String) -> [String: Any] {
        ["type": "string", "description": description]
    }

    /// A string property limited to `values`, with its default when it has one.
    private static func choice(_ values: [String], _ description: String, fallback: String?) -> [String: Any] {
        var property: [String: Any] = ["type": "string", "enum": values, "description": description]
        if let fallback { property["default"] = fallback }
        return property
    }

    // MARK: Call -> runs

    /// The `cmux team` runs of one call, in order, or the refusal of a call no verb can take.
    /// `caller` is the calling pane's seat (`TEAM_SEAT` or its by-pane record): the checker of
    /// a unit it adds, as at `open` (the opener checks the automatic unit). Missing or wrong
    /// values go to the verb as given (or as `-`), so the CLI refuses them in its own words.
    public static func runs(tool: String, arguments: [String: Any], caller: String?) -> Result<[Run], Refusal> {
        let word = { (key: String) in string(arguments[key]) }
        switch tool {
        case "team_open":
            var words = ["open"] + [word("name")].compactMap(\.self)
            if let brief = word("brief") { words += ["--brief", brief] }
            words += ["--kind", word("kind") ?? "claude"]
            if let model = word("model") { words += ["--model", model] }
            if let cwd = word("cwd") { words += ["--cwd", cwd] }
            return .success([Run(words)])
        case "team_send":
            return sendRuns(to: word("to"), text: word("text"), kind: word("kind"))
        case "team_task":
            return taskRuns(arguments, caller: caller)
        case "team_status":
            let keys = strings(arguments["ack"])
            var status = ["status"] + [word("seat")].compactMap(\.self)
            if let since = word("since") { status += ["--since", since] }
            return .success(keys.map { Run(["ack", $0]) } + [Run(status)])
        case "team_wait":
            return waitRuns(on: arguments["on"], timeout: integer(arguments["timeout_s"]))
        case "team_plan":
            return planRuns(text: arguments["text"] as? String, step: integer(arguments["step"]))
        case "team_close":
            let force = (arguments["force"] as? Bool) == true
            return .success([Run(["close"] + [word("name")].compactMap(\.self) + (force ? ["--force"] : []))])
        default:
            return .failure(Refusal(text: "REFUSED \(tool): no such team tool (\(toolNames.joined(separator: ", ")))"))
        }
    }

    /// team_send: a question is `ask`; every other kind is `send ... --kind K` (unit 2), and no
    /// kind is `send` alone, whose default is an order to the caller's own helper, else a note.
    private static func sendRuns(to: String?, text: String?, kind: String?) -> Result<[Run], Refusal> {
        switch kind {
        case nil:
            return .success([Run(["send"] + [to, text].compactMap(\.self))])
        case "ask":
            return .success([Run(["ask"] + [text].compactMap(\.self))])
        case let kind? where ["note", "order", "blocked", "stop"].contains(kind):
            return .success([Run(["send"] + [to, text].compactMap(\.self) + ["--kind", kind])])
        case let kind?:
            return .failure(Refusal(text: "REFUSED team_send: kind '\(kind)' is none of note, order, ask, blocked, stop; nothing sent"))
        }
    }

    /// team_task: one `ledger <unit> <event> <hash> <proof> [note]` line. `add` is a `spec`
    /// whose note names the seats: builder the owner, checker the caller, no lander, as the
    /// automatic unit of `open` does.
    private static func taskRuns(_ arguments: [String: Any], caller: String?) -> Result<[Run], Refusal> {
        let events = ["add": "spec", "start": "start", "stage": "staged", "clear": "cleared", "hold": "held", "drop": "dropped"]
        let action = string(arguments["action"]) ?? ""
        guard let event = events[action] else {
            return .failure(Refusal(text: "REFUSED team_task: action '\(action)' is none of add, start, stage, clear, hold, drop; nothing written"))
        }
        var note = string(arguments["note"])
        if action == "add" {
            var seats = [string(arguments["owner"]).map { "builder=\($0)" }, "checkers=\(caller ?? VmuxLedger.none)", "lander=-"].compactMap(\.self)
            if let after = string(arguments["after"]) { seats.append("after=" + after.split(whereSeparator: { $0 == "," || $0 == " " }).joined(separator: ",")) }
            note = (seats + [note].compactMap(\.self)).joined(separator: " ")
        }
        let words = ["ledger", string(arguments["unit"]) ?? VmuxLedger.none, event, string(arguments["hash"]) ?? VmuxLedger.none, string(arguments["proof"]) ?? VmuxLedger.none]
        return .success([Run(words + [note].compactMap(\.self))])
    }

    /// team_wait: `wait --children <on> --timeout <s>`, the timeout capped at ``waitCap``.
    private static func waitRuns(on: Any?, timeout: Int?) -> Result<[Run], Refusal> {
        let named = on.map(strings) ?? []
        guard named.count <= 1 else {
            return .failure(Refusal(text: "REFUSED team_wait: on takes any, all or one seat name, not \(named.count) seats"))
        }
        let seconds = min(max(timeout ?? waitCap, 1), waitCap)
        return .success([Run(["wait", "--children", named.first ?? "any", "--timeout", String(seconds)])])
    }

    /// team_plan: read (`plan`), replace (`plan set <file>`, the text in a private file) or tick
    /// (`plan step <n>`); one at a time.
    private static func planRuns(text: String?, step: Int?) -> Result<[Run], Refusal> {
        switch (text, step) {
        case (.some, .some):
            return .failure(Refusal(text: "REFUSED team_plan: give text or step, not both; nothing written"))
        case (.some(let text), nil):
            return .success([Run(["plan", "set"], planText: text)])
        case (nil, .some(let step)):
            return .success([Run(["plan", "step", String(step)])])
        case (nil, nil):
            return .success([Run(["plan"])])
        }
    }

    /// A non-blank string argument, trimmed; nil otherwise (a number is written in decimal).
    static func string(_ value: Any?) -> String? {
        let raw: String? = switch value {
        case let text as String: text
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID(): number.stringValue
        default: nil
        }
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The strings of an array argument, or of a single string.
    static func strings(_ value: Any?) -> [String] {
        if let list = value as? [Any] { return list.compactMap(string) }
        return [string(value)].compactMap(\.self)
    }

    /// An integer argument (a JSON number, or digits in a string); nil otherwise.
    static func integer(_ value: Any?) -> Int? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.intValue }
        return (value as? String).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    // MARK: Result

    /// One finished run: what it printed (stdout and stderr merged in order) and its exit
    /// status (128 + n when signal n ended it).
    public struct Outcome: Equatable, Sendable {
        public var output: String
        public var status: Int32

        /// An outcome of one run.
        public init(output: String, status: Int32) {
            self.output = output
            self.status = status
        }
    }

    /// The tool result of a call's runs: each run's output, a run that did not exit 0 marked
    /// `[exit N: meaning]` (the team commands' codes: 1 not done, 2 refused, 3 check-in or
    /// deferred). An error result when a run was not done, was refused or failed; a check-in
    /// or a deferral is an answer, not an error.
    public static func result(_ outcomes: [Outcome]) -> (text: String, isError: Bool) {
        var parts: [String] = []
        for outcome in outcomes {
            var text = outcome.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if outcome.status != 0 {
                let meaning = switch outcome.status {
                case 1: "not done"
                case 2: "refused, nothing written"
                case 3: "check-in or deferred"
                default: "failed"
                }
                text += (text.isEmpty ? "" : "\n") + "[exit \(outcome.status): \(meaning)]"
            }
            parts.append(text.isEmpty ? "done" : text)
        }
        let isError = outcomes.contains { $0.status != 0 && $0.status != 3 }
        return (parts.joined(separator: "\n"), isError)
    }
}

// MARK: - JSON-RPC

/// The protocol side of `cmux team mcp` (MCP over stdio: newline-delimited JSON-RPC 2.0): one
/// line in, what to do out. Tool calls are handed back to the caller, which runs them; this
/// type touches no process, file or socket, so it is testable alone.
public struct VmuxTeamMCPServer {
    /// What one incoming line asks for.
    public enum Action {
        /// Write this message back.
        case reply([String: Any])
        /// Run this tool, then write ``VmuxTeamMCPServer/toolReply(id:text:isError:)``.
        case call(id: Any, key: String, tool: String, arguments: [String: Any])
        /// Stop the running call with this request key; it gets no reply.
        case cancel(key: String)
        /// Nothing to answer (a notification, or a client's response).
        case ignore
    }

    /// The server's version, as `initialize` reports it.
    public let version: String

    /// A server that reports `version`.
    public init(version: String) {
        self.version = version
    }

    /// What `line` asks for. A line that is not one JSON object gets a parse error.
    public func handle(line: String) -> Action {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .ignore }
        guard let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)), let message = object as? [String: Any] else {
            return .reply(Self.error(id: NSNull(), code: -32_700, message: "Parse error: one JSON-RPC object a line"))
        }
        return handle(message)
    }

    /// What one decoded message asks for.
    public func handle(_ message: [String: Any]) -> Action {
        let params = message["params"] as? [String: Any] ?? [:]
        guard let method = message["method"] as? String else { return .ignore }
        guard let id = message["id"], !(id is NSNull) else {
            if method == "notifications/cancelled", let request = params["requestId"] { return .cancel(key: Self.key(request)) }
            return .ignore
        }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            return .reply(Self.reply(id: id, result: [
                "protocolVersion": VmuxTeamMCP.protocolVersions.contains(asked) ? asked : VmuxTeamMCP.protocolVersions[0],
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": VmuxTeamMCP.serverName, "version": version],
                "instructions": VmuxTeamMCP.instructions,
            ]))
        case "ping":
            return .reply(Self.reply(id: id, result: [:]))
        case "tools/list":
            return .reply(Self.reply(id: id, result: ["tools": VmuxTeamMCP.tools]))
        case "tools/call":
            guard let name = params["name"] as? String, VmuxTeamMCP.toolNames.contains(name) else {
                return .reply(Self.error(id: id, code: -32_602, message: "Unknown tool: \(params["name"] ?? "none"); tools: \(VmuxTeamMCP.toolNames.joined(separator: ", "))"))
            }
            return .call(id: id, key: Self.key(id), tool: name, arguments: params["arguments"] as? [String: Any] ?? [:])
        default:
            return .reply(Self.error(id: id, code: -32_601, message: "Method not found: \(method)"))
        }
    }

    /// The reply to a tool call: its text, and whether it is an error result.
    public static func toolReply(id: Any, text: String, isError: Bool) -> [String: Any] {
        reply(id: id, result: ["content": [["type": "text", "text": text]], "isError": isError])
    }

    /// A request id as a key that tells a number from a string (`3` and `"3"` differ).
    public static func key(_ id: Any) -> String {
        if let number = id as? NSNumber { return "n:" + number.stringValue }
        return "s:\(id)"
    }

    /// One message as one line of JSON, keys sorted (a stable golden), no newline.
    public static func encode(_ message: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(message),
              let data = try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return #"{"error":{"code":-32603,"message":"Internal error"},"id":null,"jsonrpc":"2.0"}"#
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// A success response.
    private static func reply(id: Any, result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    /// An error response.
    private static func error(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message] as [String: Any]]
    }
}
