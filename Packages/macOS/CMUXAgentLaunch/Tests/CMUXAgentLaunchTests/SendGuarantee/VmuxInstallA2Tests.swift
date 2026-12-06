import CMUXAgentLaunch
import Foundation
import Testing

/// Vmux install A2 (18 Nov 2026): the package half of the send guarantee. Screens, frames and
/// process tables are the real ones seen in the repro of 18 Nov (scratch panes of "Improve VMUX").
@Suite("VmuxInstallA2")
struct VmuxInstallA2Tests {
    typealias Policy = SubmitPressPolicy
    typealias Scan = ForegroundAgentScan

    // MARK: Submit events

    /// A frame of the app's stream as `cmux events` printed it on 18 Nov (seq 4276822).
    static let liveFrame = #"{"boot_id":"BB83CD0B-5496-457C-9011-1DAA09EB77A7","category":"agent","name":"agent.hook.UserPromptSubmit","occurred_at":"2026-11-18T11:40:44.828Z","payload":{"_source":"claude","hook_event_name":"UserPromptSubmit","phase":"received","prompt_length":473,"surface_id":"CBB6B813-5D8D-4021-BD5A-3F565111FFFA"},"seq":4276822,"source":"claude","surface_id":"cbb6b813-5d8d-4021-bd5a-3f565111fffa","type":"event","version":1}"#

    static func frame(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }

    @Test("A live UserPromptSubmit frame gives its sequence, pane (upper-cased), source and length")
    func parsesLiveFrame() throws {
        let event = try #require(SubmitEvent(frame: Self.frame(Self.liveFrame)))
        #expect(event == SubmitEvent(sequence: 4_276_822, surfaceID: "CBB6B813-5D8D-4021-BD5A-3F565111FFFA", source: "claude", promptLength: 473))
    }

    @Test("An ack, a heartbeat and another event name are not submit events")
    func ignoresOtherFrames() {
        #expect(SubmitEvent(frame: Self.frame(#"{"type":"ack","resume":{"latest_seq":4279824}}"#)) == nil)
        #expect(SubmitEvent(frame: Self.frame(#"{"type":"heartbeat","seq":5}"#)) == nil)
        #expect(SubmitEvent(frame: Self.frame(#"{"type":"event","name":"agent.hook.Stop","seq":7,"surface_id":"A"}"#)) == nil)
    }

    // MARK: Length

    /// Gate 2's text: 70 graphemes, 75 scalars, 79 UTF-16 units, 99 UTF-8 bytes.
    static let gateText = "Gate G2 tag g2a: caf\u{00E9} cafe\u{0301} \u{1F44D} \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} \u{6F22}\u{5B57} \u{00AB}ok\u{00BB}. Reply with the single word ok."

    @Test("Gate 2: the expected length is in graphemes, as both agents reported it (70)")
    func lengthIsGraphemes() {
        #expect(SubmitProof.expectedLength(of: Self.gateText) == 70)
        #expect(SubmitProof.judge(sent: Self.gateText, promptLength: 70) == .exact)
        // The other units would read as a merge.
        #expect(SubmitProof.judge(sent: Self.gateText, promptLength: 75) == .merged(extra: 5))
    }

    @Test("White space at the ends, tabs and a trailing backslash are not counted")
    func lengthIgnoresWhatAgentsDrop() {
        #expect(SubmitProof.expectedLength(of: "  hello world \n") == 11)
        #expect(SubmitProof.expectedLength(of: "a\tb") == 2)
        #expect(SubmitProof.expectedLength(of: "line \\") == 4)
    }

    @Test("The merged draft of 11:54 (225 + newline + 154 = 380) is a merge; a shorter prompt is a loss")
    func mergedAndLost() {
        let first = String(repeating: "a", count: 225)
        #expect(SubmitProof.judge(sent: first, promptLength: 380) == .merged(extra: 155))
        #expect(SubmitProof.judge(sent: first, promptLength: 120) == .lost(missing: 105))
        #expect(SubmitProof.judge(sent: first, promptLength: nil) == .unmeasured)
    }

    // MARK: Pressing Enter

    /// Codex's update menu, read from scratch pane B on 18 Nov at 11:53 (app: `draft`, 326).
    static let codexUpdateMenu = """
      Update available · 0.167.0 → 0.170.0
      Release notes: https://github.com/openai/codex/releases/latest
    › 1. Update now (runs `sh -c 's=$(curl -fsSL https://chatgpt.com/codex/install.sh) &&
         CODEX_NON_INTERACTIVE=1 eval "$s"'`)
      2. Skip
      3. Skip until next version
      enter continue · esc skip
    """

    /// Claude's "Switch model?" dialog (install A, 16 Nov; the app reads it as `unknown`).
    static let claudeModelDialog = """
     Switch model?
     ❯ 1. Yes, switch to Opus 5.5
       2. No, go back
    """

    /// Scratch pane B's Codex draft after the old CLI's send (18 Nov, 11:53).
    static let codexDraft = """
      /review - review any changes and find issues
    › Repro R3 tag r3a. Reply with the single word ok and do nothing else: no command, no file.
      Padding follows so the message is about two hundred and sixty characters, as NS-LEAD sent to NS-
      PRECOND this morning after the restart.
      GPT-6.1-Sol high · /private/tmp/agent/-Users-me-Projects-app/…
    """

    /// Scratch pane A's Claude draft, made visible at 11:51 (the old CLI said OK).
    static let claudeDraft = """
    ───────────────────────────────────────────────────────────────
    ❯\u{00A0}Repro R1 tag r1a. Reply with the single word ok and nothing else. This line is padding so that
      the message is about three hundred characters long, like the brief sent to the native solvers
    ───────────────────────────────────────────────────────────────
    """

    static let r3Head = Policy.head(of: "Repro R3 tag r3a. Reply with the single word ok")
    static let r1Head = Policy.head(of: "Repro R1 tag r1a. Reply with the single word ok")

    @Test("Never on Codex's update menu, though the app reads it as a draft")
    func neverOnCodexUpdateMenu() {
        let box = SubmitBoxReading(state: "draft", draftLength: 326)
        let decision = Policy.decide(box: box, previousDraftLength: 326, screen: Self.codexUpdateMenu, textHead: Self.r3Head, textSeen: true)
        #expect(decision.press == false)
        #expect(decision.reason == "a menu is on screen")
    }

    @Test("Never on Claude's numbered dialog, read as unknown")
    func neverOnClaudeMenu() {
        let decision = Policy.decide(box: SubmitBoxReading(state: "unknown"), previousDraftLength: nil, screen: Self.claudeModelDialog, textHead: Self.r1Head, textSeen: false)
        #expect(decision.press == false)
    }

    @Test("A stable draft that shows the sent text is pressed, in Codex and in Claude")
    func pressesOwnStableDraft() {
        #expect(Policy.decide(box: SubmitBoxReading(state: "draft", draftLength: 239), previousDraftLength: 239, screen: Self.codexDraft, textHead: Self.r3Head, textSeen: true).press)
        #expect(Policy.decide(box: SubmitBoxReading(state: "draft", draftLength: 299), previousDraftLength: 299, screen: Self.claudeDraft, textHead: Self.r1Head, textSeen: true).press)
    }

    @Test("A draft that changed length, or that is not the sent text, is not pressed")
    func spareChangingOrForeignDraft() {
        #expect(Policy.decide(box: SubmitBoxReading(state: "draft", draftLength: 250), previousDraftLength: 239, screen: Self.codexDraft, textHead: Self.r3Head, textSeen: true).press == false)
        #expect(Policy.decide(box: SubmitBoxReading(state: "draft", draftLength: 239), previousDraftLength: 239, screen: Self.codexDraft, textHead: Self.r1Head, textSeen: true).press == false)
        #expect(Policy.decide(box: SubmitBoxReading(state: "draft", draftLength: 239), previousDraftLength: nil, screen: Self.codexDraft, textHead: Self.r3Head, textSeen: true).press == false)
    }

    @Test("An unknown box (the 6-row pane) is pressed: gate 1 measured a spare Enter as harmless")
    func pressesUnknownBox() {
        let sixRows = "\n ▐▛███▛█   Claude Code v2.1.327\n▝▜██████▀  Opus 5.5\n\n"
        #expect(Policy.decide(box: SubmitBoxReading(state: "unknown"), previousDraftLength: nil, screen: sixRows, textHead: Self.r1Head, textSeen: false).press)
        #expect(Policy.decide(box: SubmitBoxReading(state: nil), previousDraftLength: nil, screen: nil, textHead: Self.r1Head, textSeen: false).press)
    }

    @Test("A dialog, a pane waiting on a person and an empty box are never pressed")
    func neverOnDialogPersonOrEmpty() {
        #expect(Policy.decide(box: SubmitBoxReading(state: "dialog"), previousDraftLength: nil, screen: nil, textHead: "x", textSeen: true).press == false)
        #expect(Policy.decide(box: SubmitBoxReading(state: "unknown", waitingOnHuman: true), previousDraftLength: nil, screen: nil, textHead: "x", textSeen: true).press == false)
        #expect(Policy.decide(box: SubmitBoxReading(state: "empty"), previousDraftLength: nil, screen: nil, textHead: "x", textSeen: true).press == false)
    }

    @Test("A reply that quotes a numbered list above the prompt is not a menu")
    func listInReplyIsNoMenu() {
        let screen = "⏺ Steps:\n  1. build\n  2. test\n────\n❯\u{00A0}\n────\n"
        #expect(Policy.showsSelectionMenu(screen) == false)
    }

    // MARK: Agent panes

    @Test("PRECOND: a live Codex the app does not know yet is an agent pane")
    func liveCodexUnknownToAppIsAgent() {
        let verdict = AgentPaneRule.classify(foreground: .agent(.codex), appAgent: false, screenState: "empty")
        #expect(verdict.isAgent)
        #expect(verdict.kind == .codex)
    }

    @Test("A shell in the foreground is no agent pane, whatever the app's flag or the screen")
    func shellIsNoAgent() {
        #expect(AgentPaneRule.classify(foreground: .other("zsh"), appAgent: true, screenState: "draft").isAgent == false)
    }

    @Test("Without a local agent process, the app's flag or an agent row on screen decides")
    func transportFallsBackToAppAndScreen() {
        #expect(AgentPaneRule.classify(foreground: .transport("screen"), appAgent: true, screenState: "unknown").isAgent)
        #expect(AgentPaneRule.classify(foreground: .notFound, appAgent: false, screenState: "draft").isAgent)
        #expect(AgentPaneRule.classify(foreground: .transport("ssh"), appAgent: false, screenState: "unknown").isAgent == false)
        #expect(AgentPaneRule.classify(foreground: .notFound, appAgent: false, screenState: "dialog").isAgent == false)
    }

    // MARK: Process scan

    static let codexPane = "4FDFCE1F-0000-4000-8000-000000000001"
    static let claudePane = "5076A8DD-0000-4000-8000-000000000002"
    static let shellPane = "126CE807-0000-4000-8000-000000000003"
    static let respawnedPane = "F4EEFCE5-0000-4000-8000-000000000004"

    static func process(_ pid: Int32, group: Int32, front: Int32, tty: Int32, _ argv: [String], surface: String?) -> Scan.Process {
        Scan.Process(pid: pid, processGroup: group, terminalGroup: front, terminal: tty, arguments: argv, command: (argv.first.map { ($0 as NSString).lastPathComponent }) ?? "", surfaceID: surface)
    }

    /// ttys005 and ttys006 as `ps` showed them on 18 Nov; a shell pane; a respawned pane.
    static let table: [Scan.Process] = [
        process(1160, group: 1160, front: 1562, tty: 5, [], surface: nil),
        process(1191, group: 1191, front: 1562, tty: 5, ["-zsh"], surface: codexPane),
        process(1562, group: 1562, front: 1562, tty: 5, ["/Users/u/.local/bin/codex"], surface: codexPane),
        process(4500, group: 4500, front: 1562, tty: 5, ["node_repl"], surface: codexPane),
        process(1452, group: 1452, front: 1660, tty: 6, ["-zsh"], surface: claudePane),
        process(1660, group: 1660, front: 1660, tty: 6, ["/Users/u/.local/bin/claude", "--resume", "x"], surface: claudePane),
        process(3088, group: 1660, front: 1660, tty: 6, ["/Users/u/Applications/Vmux.app/Contents/Resources/bin/cmux", "hooks"], surface: claudePane),
        process(2001, group: 2001, front: 2001, tty: 21, ["-zsh"], surface: shellPane),
        process(3001, group: 3001, front: 3001, tty: 40, ["/Users/u/.local/share/claude/versions/2.1.327"], surface: respawnedPane),
    ]

    @Test("The scan finds Codex and Claude in the foreground, a shell, and a respawned Claude")
    func scanReadsForegrounds() {
        let found = Scan.foregrounds(of: Self.table)
        #expect(found[Self.codexPane] == .agent(.codex))
        #expect(found[Self.claudePane] == .agent(.claude))
        #expect(found[Self.shellPane] == .other("zsh"))
        #expect(found[Self.respawnedPane] == .agent(.claude))
    }

    @Test("An agent in the background of a shell pane does not make it an agent pane; screen is a transport")
    func backgroundAgentAndTransport() {
        let table = [
            Self.process(10, group: 10, front: 10, tty: 50, ["-zsh"], surface: Self.shellPane),
            Self.process(11, group: 11, front: 10, tty: 50, ["claude", "-p", "x"], surface: Self.shellPane),
            Self.process(20, group: 20, front: 21, tty: 51, ["-zsh"], surface: Self.codexPane),
            Self.process(21, group: 21, front: 21, tty: 51, ["screen", "-c", "rc"], surface: Self.codexPane),
        ]
        let found = Scan.foregrounds(of: table)
        #expect(found[Self.shellPane] == .other("zsh"))
        #expect(found[Self.codexPane] == .transport("screen"))
    }

    @Test("A shell pane carries no readable id (macOS hides /bin/zsh's environment): the app's terminal finds it")
    func appTerminalFindsShellPane() {
        // ttys021: login and -zsh, neither with a readable CMUX_SURFACE_ID.
        let table = [
            Self.process(1, group: 1, front: 2, tty: 21, [], surface: nil),
            Self.process(2, group: 2, front: 2, tty: 21, ["-zsh"], surface: nil),
        ]
        #expect(Scan.foregrounds(of: table)[Self.shellPane] == nil)
        #expect(Scan.foregrounds(of: table, appTerminals: [Self.shellPane: 21])[Self.shellPane] == .other("zsh"))
    }

    @Test("A stale app terminal that another pane's processes own is not used")
    func staleAppTerminalIsIgnored() {
        // ttys004 named by the app for two panes on 18 Nov; its processes carry the Claude pane's id.
        let table = [
            Self.process(5, group: 5, front: 6, tty: 4, ["-zsh"], surface: nil),
            Self.process(6, group: 6, front: 6, tty: 4, ["/Users/u/.local/bin/claude"], surface: Self.claudePane),
        ]
        let found = Scan.foregrounds(of: table, appTerminals: [Self.shellPane: 4, Self.claudePane: 4])
        #expect(found[Self.shellPane] == nil)
        #expect(found[Self.claudePane] == .agent(.claude))
    }

    @Test("A terminal name gives its device; a path or an unknown name gives none")
    func terminalDevices() {
        #expect(Scan.terminalDevice(named: "ttys000") != nil)
        #expect(Scan.terminalDevice(named: "../etc/passwd") == nil)
        #expect(Scan.terminalDevice(named: "ttys-none") == nil)
    }

    @Test("Program names: claude, codex, a version binary, Node scripts; not a script named claude-sync")
    func agentNames() {
        #expect(Scan.agentKind(arguments: ["claude"]) == .claude)
        #expect(Scan.agentKind(arguments: ["/x/.codex/packages/standalone/releases/0.167.0/bin/codex"]) == .codex)
        #expect(Scan.agentKind(arguments: ["node", "/x/lib/node_modules/@openai/codex/bin/codex.js"]) == .codex)
        #expect(Scan.agentKind(arguments: ["claude-sync.sh"]) == nil)
        #expect(Scan.agentKind(arguments: ["-zsh"]) == nil)
    }

    @Test("Live: when VMUX_A2_LIVE_SURFACE is set, the kernel scan sees that pane's agent")
    func liveScan() {
        guard let surface = ProcessInfo.processInfo.environment["VMUX_A2_LIVE_SURFACE"] else { return }
        let found = Scan.snapshot()
        if surface == "ALL" {
            for (pane, verdict) in found.sorted(by: { $0.key < $1.key }) { print("live scan: \(pane.prefix(8)) \(verdict)") }
            return
        }
        #expect(found[surface.uppercased()] != nil)
        print("live scan: \(found.count) panes; \(surface): \(String(describing: found[surface.uppercased()]))")
    }
}
