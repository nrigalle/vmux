import CMUXAgentLaunch
import Foundation
import Testing

/// Team unit 8: Codex and agy seats in the team commands. Every input below copies the shape of
/// a real record (agy 1.5.24 session transcript, Codex 0.171 rollout, agy's hook contract), with
/// neutral text. Each capability has a counter-example that must be refused.
@Suite("VmuxTeamKinds")
struct VmuxTeamKindsTests {
    static let brief = "You are the seat GEM-1 of the team. Read /tmp/t/brief.md, then follow the brief. Orders and questions for your seat are in /tmp/t/seats/GEM-1/MAILBOX.md."
    /// 2026-12-07T04:37:09Z, the second agy wrote the brief at.
    static let taken = 1_796_618_229.0

    /// One line of agy's transcript_full.jsonl as agy 1.5.24 writes a prompt (integrate-3b F1).
    static func agyInput(_ prompt: String, at created: String = "2026-12-07T04:37:09Z") -> String {
        let content = "<USER_REQUEST>\n" + prompt + "\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is 04:37.\n</ADDITIONAL_METADATA>"
        let row: [String: Any] = ["step_index": 0, "source": "USER_EXPLICIT", "type": "USER_INPUT", "status": "DONE", "created_at": created, "content": content]
        return String(decoding: try! JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), as: UTF8.self)
    }

    /// One rollout line as Codex 0.171 writes a user message: its environment text, then the prompt.
    static func codexUser(_ prompt: String, at stamp: String = "2026-12-07T04:37:09.412Z") -> String {
        let content: [[String: Any]] = [["type": "input_text", "text": "<environment_context>cwd /tmp/t</environment_context>"], ["type": "input_text", "text": prompt]]
        let row: [String: Any] = ["timestamp": stamp, "type": "response_item", "payload": ["type": "message", "role": "user", "content": content]]
        return String(decoding: try! JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), as: UTF8.self)
    }

    // MARK: open confirms each kind on its own record

    @Test("agy is confirmed by the brief in its session transcript, not by its prompt history")
    func agyTranscriptConfirms() {
        let planner = #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-07T04:37:10Z","content":"GEM-1 ready"}"#
        #expect(VmuxTeamKind.agyTranscriptHolds(prompt: Self.brief, since: Self.taken + 0.6, lines: [Self.agyInput(Self.brief), planner]))
        // Counter-examples: an older prompt, another prompt, a model step quoting the brief, a torn line.
        #expect(!VmuxTeamKind.agyTranscriptHolds(prompt: Self.brief, since: Self.taken + 1, lines: [Self.agyInput(Self.brief)]))
        #expect(!VmuxTeamKind.agyTranscriptHolds(prompt: Self.brief, since: Self.taken, lines: [Self.agyInput(Self.brief + " more")]))
        let quoted = planner.replacingOccurrences(of: "GEM-1 ready", with: "<USER_REQUEST>\\n" + Self.brief + "\\n</USER_REQUEST>")
        #expect(!VmuxTeamKind.agyTranscriptHolds(prompt: Self.brief, since: Self.taken, lines: [quoted, "{\"type\":\"USER_INPUT\""]))
    }

    @Test("Codex is confirmed by the brief as a user message of its rollout")
    func codexRolloutConfirms() {
        let meta = #"{"timestamp":"2026-12-07T04:37:08.900Z","type":"session_meta","payload":{"id":"s-1","cwd":"/tmp/t"}}"#
        #expect(VmuxTeamKind.codexRolloutHolds(prompt: Self.brief, since: Self.taken, lines: [meta, Self.codexUser(Self.brief)]))
        let event = #"{"timestamp":"2026-12-07T04:37:09.500Z","type":"event_msg","payload":{"type":"user_message","message":"BRIEF"}}"#
        #expect(VmuxTeamKind.codexRolloutHolds(prompt: Self.brief, since: Self.taken, lines: [event.replacingOccurrences(of: "BRIEF", with: Self.brief)]))
        // Counter-examples: before the launch, another prompt, the assistant repeating it.
        #expect(!VmuxTeamKind.codexRolloutHolds(prompt: Self.brief, since: Self.taken + 2, lines: [Self.codexUser(Self.brief)]))
        #expect(!VmuxTeamKind.codexRolloutHolds(prompt: Self.brief, since: Self.taken, lines: [Self.codexUser("hello")]))
        let assistant = Self.codexUser(Self.brief).replacingOccurrences(of: "\"role\":\"user\"", with: "\"role\":\"assistant\"")
        #expect(!VmuxTeamKind.codexRolloutHolds(prompt: Self.brief, since: Self.taken, lines: [assistant]))
    }

    // MARK: launch

    @Test("A Codex seat starts through the pane's Codex shim, unsandboxed, trusted for the session")
    func codexLaunch() {
        let inner = VmuxTeamLaunch.codexInnerCommand(folder: "/tmp/team", seat: "CDX-1", model: nil, prompt: Self.brief, teamBin: nil, workdir: "/tmp/work")
        #expect(inner.hasPrefix("cd '/tmp/work' || exit 1; export TEAM_SEAT='CDX-1' VMUX_TEAM_FOLDER='/tmp/team'; "))
        #expect(inner.contains(#"exec "${CMUX_CODEX_WRAPPER_SHIM:?no codex wrapper shim in this pane}" --dangerously-bypass-approvals-and-sandbox"#))
        #expect(inner.contains("-c check_for_update_on_startup=false"))
        #expect(inner.contains(#"-c 'projects."/tmp/work".trust_level="trusted"' -c 'projects."/tmp/team".trust_level="trusted"'"#))
        #expect(!inner.contains("--model") && !inner.contains("--sandbox ") && !inner.contains("CLAUDE"))
        #expect(inner.hasSuffix(" " + ClaudeAccountStore.shellQuote(Self.brief)))
        let modelled = VmuxTeamLaunch.codexInnerCommand(folder: "/tmp/team", seat: "CDX-1", model: "gpt-6.2-sol", prompt: "go", teamBin: "/tmp/team/scripts/team-bin")
        #expect(modelled.contains(#"--model 'gpt-6.2-sol'"#) && modelled.contains("export PATH='/tmp/team/scripts/team-bin'"))
        #expect(modelled.components(separatedBy: "trust_level").count == 2)
        let agy = VmuxTeamLaunch.agyInnerCommand(folder: "/tmp/team", seat: "GEM-1", model: nil, prompt: "go", agyPath: nil, teamBin: nil)
        #expect(!agy.contains("--model") && agy.contains("-i 'go'"))
    }

    @Test("The caller's kind comes from the nearest Vmux wrapper, else Claude Code's own mark")
    func callerKind() {
        #expect(VmuxTeamKind.of(environment: ["CMUX_AGENT_LAUNCH_KIND": "codex", "CLAUDECODE": "1"]) == "codex")
        #expect(VmuxTeamKind.of(environment: ["CMUX_AGENT_LAUNCH_KIND": "antigravity"]) == "agy")
        #expect(VmuxTeamKind.of(environment: ["CMUX_AGENT_LAUNCH_KIND": "claude"]) == "claude")
        #expect(VmuxTeamKind.of(environment: ["CLAUDECODE": "1"]) == "claude")
        #expect(VmuxTeamKind.of(environment: ["CMUX_AGENT_LAUNCH_KIND": "grok"]) == nil)
        #expect(VmuxTeamKind.of(environment: [:]) == nil)
        #expect(VmuxTeamKind.hookStore("agy") == "antigravity" && VmuxTeamKind.hookStore("codex") == "codex" && VmuxTeamKind.hookStore("x") == nil)
        #expect(VmuxTeamKind.shimVariable("codex") == "CMUX_CODEX_WRAPPER_SHIM" && VmuxTeamKind.shimVariable("agy") == "CMUX_AGY_WRAPPER_SHIM")
    }

    // MARK: hooks per kind

    @Test("agy gets a team hook's text as one injected system message; Claude and Codex as is")
    func hookAnswerPerKind() throws {
        let claude = try #require(VmuxTeamHook.hookJSON(event: "SessionStart", context: "VMUX TEAM: you are helper GEM-1."))
        #expect(VmuxTeamKind.hookAnswer(claude, kind: "codex") == claude)
        #expect(VmuxTeamKind.hookAnswer(claude, kind: "claude") == claude)
        let agy = try #require(VmuxTeamKind.hookAnswer(claude, kind: "agy").data(using: .utf8))
        let steps = try #require((try JSONSerialization.jsonObject(with: agy) as? [String: Any])?["injectSteps"] as? [[String: Any]])
        #expect((steps.first?["systemMessage"] as? [String: Any])?["systemMessage"] as? String == "VMUX TEAM: you are helper GEM-1.")
        #expect(VmuxTeamKind.hookAnswer("{}", kind: "agy") == "{}")
        #expect(VmuxTeamKind.agyContinue("ORDER-1") == #"{"decision":"continue","reason":"ORDER-1"}"#)
        #expect(VmuxTeamKind.agyFirstInvocation([:]) && VmuxTeamKind.agyFirstInvocation(["invocationNum": 0]))
        #expect(!VmuxTeamKind.agyFirstInvocation(["invocationNum": 3]))
    }

    @Test("Codex's SessionStart carries the team context companion; the older shape stays removable")
    func codexSchema() {
        let start = CodexHookInjectionSchema.current.events.first { $0.agentEvent == "SessionStart" }
        #expect(start?.companion?.cmuxSubcommand == "team-context")
        let line = start?.configValue { "cmux hooks codex \($0)" } ?? ""
        #expect(line.contains("cmux hooks codex session-start") && line.contains("cmux hooks codex team-context"))
    }

    @Test("agy drains orders by its hook now: its nudge is the plain line, no ORDERS.md")
    func agyDrains() {
        #expect(VmuxTeamNudge.drainingKinds.isSuperset(of: ["claude", "codex", "agy"]))
        #expect(VmuxTeamNudge.needsNudge(kind: "agy") && VmuxTeamNudge.needsNudge(kind: "codex") && !VmuxTeamNudge.needsNudge(kind: "claude"))
    }

    // MARK: F3

    @Test("A lead in a bare shell is refused with the reason: leads are agent panes")
    func bareShellLeadSaysWhy() {
        var seat = VmuxTeamSeat(seat: "H1", workspaceID: "w", surfaceID: "s", surfaceRef: "surface:1", stableSurfaceID: "-", role: "-", model: "m", account: "-", session: "-", openedAt: "t")
        seat.parent = "LEAD"
        let why = VmuxTeamSeats.closerRefusal(caller: "LEAD", proven: false, seat: "H1", seats: ["H1": seat], lead: "LEAD",
                                              unproven: "no process above this command names its pane")
        #expect(why?.contains("no process above this command names its pane") == true)
        #expect(why?.contains("Leads and seats are agent panes (Claude, Codex or agy)") == true)
    }

    // MARK: Seat states per kind

    /// One journal row of the live run of 7 Dec 2026 (run 3): kind, sequence, the offset of its
    /// occurred time from 14:55:00Z in ms, native event, declared phase.
    typealias Row = (kind: String, sequence: Int64, offset: Int64, native: String, declared: String?)

    /// Folds `rows` for one pane and gives its record.
    static func fold(_ rows: [Row]) -> VmuxTeamHookRecord? {
        var fold = VmuxTeamHookFold()
        for row in rows {
            let event = VmuxTeamHookFold.Event(kind: row.kind, sequence: row.sequence, occurredAtMs: 1_796_655_300_000 + row.offset,
                                               declaredPhase: row.declared, nativeEvent: row.native.isEmpty ? nil : row.native, session: "s")
            fold.apply(event, pane: "P")
        }
        return fold.records["P"]
    }

    @Test("Seat states per kind from real journal rows: a Codex wake turn and agy's model calls end idle")
    func seatStatesFoldRealCodexAndAgyRows() {
        // Codex's wake turn: its Stop (seq 47) carries the turn's start time, older than the
        // tool call before it (seq 45, 46); the journal sequence decides, so the turn ends.
        let codex: [Row] = [("agent.turn.started", 37, 57_663, "UserPromptSubmit", nil),
                            ("agent.state.changed", 45, 63_459, "PreToolUse", "running"),
                            ("agent.attention.resolved", 46, 63_969, "PostToolUse", "running")]
        #expect(Self.fold(codex)?.phase == .working)
        #expect(Self.fold(codex + [("agent.turn.completed", 47, 57_663, "Stop", nil)])?.phase == .idle)
        // agy: each model call is a turn start (PreInvocation); its Stop, then a second
        // completion with no native event, leave it idle.
        let agy: [Row] = [("agent.session.started", 15, 21_000, "SessionStart", nil),
                          ("agent.turn.started", 18, 22_000, "UserPromptSubmit", nil),
                          ("agent.turn.started", 19, 22_000, "PreInvocation", nil),
                          ("agent.turn.started", 32, 48_000, "PreInvocation", nil),
                          ("agent.turn.completed", 33, 53_000, "Stop", nil),
                          ("agent.turn.completed", 34, 53_000, "", nil)]
        #expect(Self.fold(Array(agy.dropLast(2)))?.phase == .working)
        #expect(Self.fold(agy)?.phase == .idle)
    }
}
