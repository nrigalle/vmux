import CMUXAgentLaunch
import Foundation
import Testing

/// Unit 6 of the team design (DESIGN.md §1 MCP server, §4 row 6): the pure side of
/// `cmux team mcp`. The tool list (schema and description budget), what each call runs (each
/// tool is its CLI verb: these words go to `cmux team`), the JSON-RPC exchange and the result
/// text. The real server on a fake app socket: tests/test_vmux_team_mcp.py. CPU only: string
/// and JSON work, nothing for a GPU. Each test names the counter-example it must catch.
@Suite("VmuxTeamMCP")
struct VmuxTeamMCPTests {
    /// The words of a call's runs, or its refusal text.
    static func words(_ tool: String, _ arguments: [String: Any], caller: String? = "LEAD") -> [[String]]? {
        guard case .success(let runs) = VmuxTeamMCP.runs(tool: tool, arguments: arguments, caller: caller) else { return nil }
        return runs.map(\.words)
    }

    /// The refusal text of a call no verb takes; nil when it runs.
    static func refusal(_ tool: String, _ arguments: [String: Any]) -> String? {
        guard case .failure(let refusal) = VmuxTeamMCP.runs(tool: tool, arguments: arguments, caller: "LEAD") else { return nil }
        return refusal.text
    }

    // MARK: Tool list

    /// At most 7 tools, the design's names, each a valid object schema whose required keys are
    /// properties. Counter-examples: an 8th tool, a renamed one, a required key with no property.
    @Test func listIsTheDesignsSevenTools() throws {
        #expect(VmuxTeamMCP.toolNames == ["team_open", "team_send", "team_task", "team_status", "team_wait", "team_plan", "team_close"])
        for tool in VmuxTeamMCP.tools {
            let schema = try #require(tool["inputSchema"] as? [String: Any])
            let properties = try #require(schema["properties"] as? [String: Any])
            #expect(schema["type"] as? String == "object")
            #expect(Set(schema["required"] as? [String] ?? []).isSubset(of: Set(properties.keys)))
            #expect(!(tool["description"] as? String ?? "").isEmpty)
            #expect(JSONSerialization.isValidJSONObject(tool))
        }
    }

    /// Every description together, the server's instructions included, fits 3,500 UTF-8 bytes
    /// (DESIGN.md §1). Counter-example: the budget counted without the property descriptions.
    @Test func descriptionsFitTheBudget() {
        var counted = VmuxTeamMCP.instructions.utf8.count
        for tool in VmuxTeamMCP.tools {
            counted += (tool["description"] as? String)?.utf8.count ?? 0
            let properties = (tool["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]] ?? [:]
            counted += properties.values.reduce(0) { $0 + (($1["description"] as? String)?.utf8.count ?? 0) }
        }
        #expect(counted == VmuxTeamMCP.descriptionBytes)
        #expect(VmuxTeamMCP.descriptionBytes <= VmuxTeamMCP.descriptionBudget)
    }

    // MARK: Each tool = its CLI verb

    /// Each call becomes the words of its own verb, nothing invented. Counter-examples: a
    /// default kind dropped, a missing value invented, a wait past 600 s, a STOP sent as a note.
    @Test func eachToolRunsItsVerb() {
        #expect(Self.words("team_open", ["name": "HELPER-1", "brief": "b.md", "model": "haiku", "cwd": "/w"]) == [["open", "HELPER-1", "--brief", "b.md", "--kind", "claude", "--model", "haiku", "--cwd", "/w"]])
        #expect(Self.words("team_open", ["name": "HELPER-1", "brief": "b.md", "kind": "codex"]) == [["open", "HELPER-1", "--brief", "b.md", "--kind", "codex"]])
        #expect(Self.words("team_open", [:]) == [["open", "--kind", "claude"]])
        #expect(Self.words("team_send", ["to": "HELPER-1", "text": "go on"]) == [["send", "HELPER-1", "go on"]])
        #expect(Self.words("team_send", ["to": "lead", "text": "which base?", "kind": "ask"]) == [["ask", "which base?"]])
        #expect(Self.words("team_status", [:]) == [["status"]])
        #expect(Self.words("team_status", ["seat": "A", "since": "c1", "ack": ["k1", "k2"]]) == [["ack", "k1"], ["ack", "k2"], ["status", "A", "--since", "c1"]])
        #expect(Self.words("team_wait", [:]) == [["wait", "--children", "any", "--timeout", "600"]])
        #expect(Self.words("team_wait", ["on": ["HELPER-1"], "timeout_s": 5_000]) == [["wait", "--children", "HELPER-1", "--timeout", "600"]])
        #expect(Self.words("team_wait", ["on": "all", "timeout_s": 0]) == [["wait", "--children", "all", "--timeout", "1"]])
        #expect(Self.words("team_plan", [:]) == [["plan"]])
        #expect(Self.words("team_plan", ["step": 2]) == [["plan", "step", "2"]])
        #expect(Self.words("team_close", ["name": "HELPER-1", "force": true]) == [["close", "HELPER-1", "--force"]])
        #expect(Self.words("team_close", ["name": "HELPER-1", "force": false]) == [["close", "HELPER-1"]])
        if case .success(let runs) = VmuxTeamMCP.runs(tool: "team_plan", arguments: ["text": "# Ship\n- [ ] one\n"], caller: nil) {
            #expect(runs == [VmuxTeamMCP.Run(["plan", "set"], planText: "# Ship\n- [ ] one\n")])
        } else {
            Issue.record("team_plan text did not run plan set")
        }
    }

    /// team_task is one ledger line; add names the owner as builder and the caller as checker,
    /// as `open` does for the automatic unit. Counter-examples: the checker taken from the
    /// arguments, `after` passed with spaces, a missing hash invented instead of `-`.
    @Test func taskIsOneLedgerLine() {
        let add = Self.words("team_task", ["action": "add", "unit": "u1", "owner": "HELPER-1", "after": "u0, u2", "note": "write the docs"])
        #expect(add == [["ledger", "u1", "spec", "-", "-", "builder=HELPER-1 checkers=LEAD lander=- after=u0,u2 write the docs"]])
        #expect(Self.words("team_task", ["action": "add", "unit": "u1", "owner": "A"], caller: nil) == [["ledger", "u1", "spec", "-", "-", "builder=A checkers=- lander=-"]])
        #expect(Self.words("team_task", ["action": "start", "unit": "u1"]) == [["ledger", "u1", "start", "-", "-"]])
        #expect(Self.words("team_task", ["action": "stage", "unit": "u1", "hash": "abc1234", "proof": "seats/A/REPORT.md", "note": "base=0123456789ab"]) == [["ledger", "u1", "staged", "abc1234", "seats/A/REPORT.md", "base=0123456789ab"]])
        #expect(Self.words("team_task", ["action": "clear", "unit": "u1", "hash": "abc1234"]) == [["ledger", "u1", "cleared", "abc1234", "-"]])
        #expect(Self.words("team_task", ["action": "hold", "unit": "u1"]) == [["ledger", "u1", "held", "-", "-"]])
        #expect(Self.words("team_task", ["action": "drop", "unit": "u1", "note": "not needed"]) == [["ledger", "u1", "dropped", "-", "-", "not needed"]])
    }

    /// What no verb can take is refused by name, nothing run. Counter-examples: an unknown
    /// kind, two seats to wait on (the verb takes one), text and step together, an unknown
    /// action or tool. A STOP, an order, a block or an explicit note keep their kind on `send`
    /// (unit 2): never a plain note, which would drop what a STOP means.
    @Test func whatNoVerbTakesIsRefusedByName() throws {
        for kind in ["note", "order", "blocked", "stop"] {
            #expect(Self.words("team_send", ["to": "A", "text": "halt", "kind": kind]) == [["send", "A", "halt", "--kind", kind]])
        }
        #expect(Self.refusal("team_send", ["to": "A", "text": "x", "kind": "shout"])?.hasPrefix("REFUSED team_send: kind 'shout'") == true)
        #expect(Self.refusal("team_wait", ["on": ["A", "B"]])?.hasPrefix("REFUSED team_wait") == true)
        #expect(Self.refusal("team_plan", ["text": "# P", "step": 1])?.hasPrefix("REFUSED team_plan") == true)
        #expect(Self.refusal("team_task", ["action": "approve", "unit": "u1"])?.hasPrefix("REFUSED team_task: action 'approve'") == true)
        #expect(Self.refusal("team_dance", [:])?.hasPrefix("REFUSED team_dance: no such team tool") == true)
    }

    // MARK: Result

    /// Exit codes keep their meaning: 2 refused and 1 not done are errors, 3 (check-in,
    /// deferred) is an answer. Counter-examples: a refusal shown as a success, a check-in as an
    /// error, an empty success with no text.
    @Test func resultKeepsTheExitMeaning() {
        #expect(VmuxTeamMCP.result([.init(output: "NEWS A done\n", status: 0)]) == ("NEWS A done", false))
        #expect(VmuxTeamMCP.result([.init(output: "", status: 0)]) == ("done", false))
        #expect(VmuxTeamMCP.result([.init(output: "REFUSED close A: no hand-off\n", status: 2)]) == ("REFUSED close A: no hand-off\n[exit 2: refused, nothing written]", true))
        #expect(VmuxTeamMCP.result([.init(output: "CHECK-IN after 5 s: A working", status: 3)]).isError == false)
        #expect(VmuxTeamMCP.result([.init(output: "UNSUBMITTED A", status: 1)]).text.hasSuffix("[exit 1: not done]"))
        #expect(VmuxTeamMCP.result([.init(output: "", status: 143)]) == ("[exit 143: failed]", true))
        let both = VmuxTeamMCP.result([.init(output: "REFUSED ack: not built yet", status: 2), .init(output: "board", status: 0)])
        #expect(both.text == "REFUSED ack: not built yet\n[exit 2: refused, nothing written]\nboard")
        #expect(both.isError)
    }

    // MARK: JSON-RPC

    /// The protocol side. Counter-examples: an unknown client version echoed, a notification
    /// answered, a cancel not mapped to its request, an unknown tool run, a bad line ignored.
    @Test func protocolExchange() throws {
        let server = VmuxTeamMCPServer(version: "1.2.3")
        guard case .reply(let hello) = server.handle(line: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#) else {
            Issue.record("initialize got no reply")
            return
        }
        let result = try #require(hello["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2025-06-18")
        #expect((result["serverInfo"] as? [String: Any])?["name"] as? String == "vmux_team")
        #expect(result["instructions"] as? String == VmuxTeamMCP.instructions)
        if case .reply(let odd) = server.handle(line: #"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#) {
            #expect((odd["result"] as? [String: Any])?["protocolVersion"] as? String == VmuxTeamMCP.protocolVersions[0])
        }
        #expect(Self.isIgnore(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)))
        if case .reply(let list) = server.handle(line: #"{"jsonrpc":"2.0","id":"l","method":"tools/list"}"#) {
            #expect(((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.count == 7)
        } else {
            Issue.record("tools/list got no reply")
        }
        guard case let .call(_, key, tool, arguments) = server.handle(line: #"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"team_wait","arguments":{"on":"any"}}}"#) else {
            Issue.record("tools/call was not handed back")
            return
        }
        #expect(key == "n:7" && tool == "team_wait" && arguments["on"] as? String == "any")
        guard case .cancel(let cancelled) = server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7}}"#) else {
            Issue.record("cancel not mapped")
            return
        }
        #expect(cancelled == key)
        #expect(VmuxTeamMCPServer.key("7") != VmuxTeamMCPServer.key(7))
        #expect(Self.errorCode(server.handle(line: #"{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"rm_rf"}}"#)) == -32_602)
        #expect(Self.errorCode(server.handle(line: #"{"jsonrpc":"2.0","id":9,"method":"resources/list"}"#)) == -32_601)
        #expect(Self.errorCode(server.handle(line: "not json")) == -32_700)
        let reply = VmuxTeamMCPServer.encode(VmuxTeamMCPServer.toolReply(id: 7, text: "NEWS A done", isError: false))
        #expect(reply == #"{"id":7,"jsonrpc":"2.0","result":{"content":[{"text":"NEWS A done","type":"text"}],"isError":false}}"#)
    }

    /// Whether an action is `.ignore`.
    static func isIgnore(_ action: VmuxTeamMCPServer.Action) -> Bool {
        if case .ignore = action { return true }
        return false
    }

    /// The JSON-RPC error code of a reply action; nil for anything else.
    static func errorCode(_ action: VmuxTeamMCPServer.Action) -> Int? {
        guard case .reply(let message) = action else { return nil }
        return (message["error"] as? [String: Any])?["code"] as? Int
    }
}
