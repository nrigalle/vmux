import CMUXAgentLaunch
import Foundation
import Testing

/// Vmux install A, fix round 1 (16 Nov 2026): the package half of the reviewer's P1-1, P2-3,
/// P2-4 and P3 (alias kept), one test per finding, with real record shapes.
@Suite("VmuxInstallAFixRound1")
struct VmuxInstallAFixRound1Tests {
    typealias M = ClaudeAccountModelLimitTests
    typealias A = VmuxInstallATests
    typealias E = ClaudeTranscriptEvidence

    /// A `user` record with `content` (JSON-escaped already) at `at`.
    static func user(_ content: String, at: Double) -> String {
        #"{"type":"user","isSidechain":false,"timestamp":"\#(A.stamp(at))","message":{"role":"user","content":"\#(content)"}}"#
    }

    // The three records `/model claude-opus-5-5` left on seat cb18e32d, 15 Nov 2026, 17:17:28.
    static func modelCommand(at: Double) -> [String] {
        [
            #"{"type":"user","isMeta":true,"isSidechain":false,"timestamp":"\#(A.stamp(at))","message":{"role":"user","content":"<local-command-caveat>The command below was run directly in Claude Code, not sent to you as a request, and its output goes straight to the user. It's recorded here as context for later messages.</local-command-caveat>"}}"#,
            user(#"<command-name>/model</command-name>\n            <command-message>model</command-message>\n            <command-args>claude-opus-5-5</command-args>"#, at: at),
            user(#"<local-command-stdout>Set model to `Opus 5.5` and saved as your default for new sessions</local-command-stdout>"#, at: at),
        ]
    }

    // MARK: P1-1: a slash or shell command proves itself by its own record

    @Test("P1-1: `/model x` is proven by the <command-name>/model record (real shape, seat cb18e32d)")
    func slashCommandIsProven() {
        let since = M.now
        #expect(E.submitEvidence(text: "/model claude-opus-5-5", since: since, transcriptLines: Self.modelCommand(at: since + 1)) == .sent)
        // Before the send it is an older command; another command is not this one.
        #expect(E.submitEvidence(text: "/model claude-opus-5-5", since: since, transcriptLines: Self.modelCommand(at: since - 60)) == ClaudeSubmitEvidence.none)
        let effort = Self.user(#"<command-name>/effort</command-name>\n            <command-message>effort</command-message>\n            <command-args>max</command-args>"#, at: since + 1)
        #expect(E.submitEvidence(text: "/model claude-opus-5-5", since: since, transcriptLines: [effort]) == ClaudeSubmitEvidence.none)
        // A skill with arguments: the name decides, never "other text".
        let skill = Self.user(#"<command-name>/review</command-name>\n            <command-message>review</command-message>\n            <command-args>the diff</command-args>"#, at: since + 1)
        #expect(E.submitEvidence(text: "/review the diff", since: since, transcriptLines: [skill]) == .sent)
        // A typed prompt after the send does not turn a command into "other text".
        #expect(E.submitEvidence(text: "/model claude-opus-5-5", since: since, transcriptLines: [A.prompt("hello", at: since + 1)]) == ClaudeSubmitEvidence.none)
    }

    @Test("P1-1: `!cmd` is proven by its <bash-input> record")
    func shellCommandIsProven() {
        let since = M.now
        #expect(E.submitEvidence(text: "!brain doctor", since: since, transcriptLines: [Self.user("<bash-input>brain doctor</bash-input>", at: since + 1)]) == .sent)
        #expect(E.submitEvidence(text: "!brain doctor", since: since, transcriptLines: [Self.user("<bash-input>ls</bash-input>", at: since + 1)]) == ClaudeSubmitEvidence.none)
    }

    // MARK: Point 8: commands, and a session with no prompt yet

    @Test("Point 8: a command is told from a prompt; a transcript with no prompt yet takes the proof")
    func commandsAndFirstPrompt() {
        #expect(E.isCommand("/model claude-opus-5-5") && E.isCommand("  !ls") && !E.isCommand("Reply OK"))
        let since = M.now
        // Only hook, attachment and command records: no prompt yet.
        let quiet = Self.modelCommand(at: since) + [#"{"type":"attachment","timestamp":"\#(A.stamp(since))","isSidechain":false,"attachment":{"type":"hook_success"}}"#]
        #expect(!E.hasPrompt(transcriptLines: quiet))
        #expect(E.hasPrompt(transcriptLines: quiet + [A.prompt("brief: run the tests", at: since + 1)]))
    }

    // MARK: P2-3: a parked team seat that cannot switch is not pending

    static func parkedState(from account: String, slot: ClaudeAccountSlotState) -> ClaudeAccountState {
        var state = ClaudeAccountState(slots: [account: slot])
        state.decisions[A.fableRecord] = ClaudeAccountDecision(outcome: .parked, session: A.session, from: account, to: nil, at: M.now - 600)
        state.parked = [ClaudeParkedSession(session: A.session, from: account, workspaceID: "w", surfaceID: "p", command: "c", at: M.now - 600)]
        return state
    }

    @Test("P2-3: a parked team seat whose account has no room, or that already runs the target family, is not pending")
    func parkedSeatThatCannotSwitchIsNotPending() {
        let engine = ClaudeAccountEngine()
        let fable = [M.fableReply, M.fableLimit]
        // Room left: pending (the switch can happen).
        #expect(engine.pendingFailure(transcriptLines: fable, state: Self.parkedState(from: "default", slot: ClaudeAccountSlotState()), now: M.now, inPlaceModel: A.opus) != nil)
        // The whole account is out: not pending, at every scan.
        let out = ClaudeAccountSlotState(outUntil: M.now + 86_400)
        #expect(engine.pendingFailure(transcriptLines: fable, state: Self.parkedState(from: "default", slot: out), now: M.now, inPlaceModel: A.opus) == nil)
        // An Opus seat at an Opus-only limit: switching to Opus is no switch.
        let opusReply = A.reply(A.opus, at: M.now - 700)
        let opusLimit = M.fableLimit.replacingOccurrences(of: "seven_day_overage_included", with: "seven_day_opus")
        #expect(engine.pendingFailure(transcriptLines: [opusReply, opusLimit], state: Self.parkedState(from: "default", slot: ClaudeAccountSlotState()), now: M.now, inPlaceModel: A.opus) == nil)
    }

    // MARK: P2-4: a Fable mark needs a clearly newer reply, from a session that did not fail

    @Test("P2-4: a reply in flight at the mark (1 s later, 15 Nov 17:14:47) or from a session that then failed ends nothing")
    func markNeedsAClearlyNewerReply() {
        let engine = ClaudeAccountEngine()
        let account = ClaudeAccount(id: "1", directory: "/s/1")
        let since = M.now - 600
        let cases: [(reply: Double, endsOnFailure: Bool, clears: Bool)] = [
            (since + 1, false, false),      // the 15 Nov case: already running when the limit came
            (since + 119, false, false),
            (since + 120, false, true),
            (since + 300, true, false),     // its transcript ends on the limit now
        ]
        for item in cases {
            var state = A.markedState(since: since)
            _ = engine.clearModelMark(account: account, reply: ClaudeReply(model: "claude-fable-5-2", at: item.reply), processStart: since - 3_600, endsOnFailure: item.endsOnFailure, state: &state, now: M.now)
            #expect((state.slots["1"]?.modelOutUntil?["fable"] == nil) == item.clears, "reply \(item.reply - since) s after the mark, failed \(item.endsOnFailure)")
        }
    }

    // MARK: P3: an alias or a [1m] id of the same family is kept at a move

    @Test("P3: a launch alias or [1m] id of the current family is kept; another family is replaced")
    func aliasOfSameFamilyIsKept() throws {
        for launched in ["opusplan", "claude-opus-5-5[1m]", "opus"] {
            let command = try #require(A.resume(launch: ["claude", "--model", launched, "--effort", "high"], model: A.opus))
            #expect(command.contains(launched), "\(launched) lost: \(command)")
        }
        let replaced = try #require(A.resume(launch: ["claude", "--model", "claude-fable-5-2[1m]"], model: A.opus))
        #expect(replaced.contains(A.opus) && !replaced.contains("fable"))
    }
}
