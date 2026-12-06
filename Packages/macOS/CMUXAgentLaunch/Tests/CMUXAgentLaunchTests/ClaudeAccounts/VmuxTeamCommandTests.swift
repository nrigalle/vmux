import CMUXAgentLaunch
import Foundation
import Testing

/// Team commands (6 Dec 2026): the pure decisions behind `cmux team open|send|ledger|idle|close`.
/// Each capability has a counter-example that must be refused or flagged.
@Suite("VmuxTeamCommands")
struct VmuxTeamCommandTests {
    // MARK: Ledger

    /// One case of the fixture judged by the team's own `ledger_state.py`.
    struct GoldenCase: Decodable {
        let fields: [String]
        let flaw: String
        let told: [String]
        let phase: String
        let waits: [String]
    }

    @Test("The Swift ledger judges 2000 random lines exactly as the team's Python ledger")
    func ledgerMatchesPython() throws {
        let cases = try JSONDecoder().decode([GoldenCase].self, from: Data(VmuxLedgerGolden.json.utf8))
        #expect(cases.count == 2_000)
        var ledger = VmuxLedger(lead: "VMUX-LEAD", command: "scripts/ledger.sh")
        var accepted = 0
        for (index, golden) in cases.enumerated() {
            let f = golden.fields
            let line = VmuxLedgerLine(when: f[0], unit: f[1], seat: f[2], event: f[3], digest: f[4], proof: f[5], note: f[6])
            let flaw = ledger.refusal(line)
            #expect((flaw == nil) == golden.flaw.isEmpty, "line \(index): swift \(flaw ?? "accepted"), python \(golden.flaw)")
            // Texts that name the logging command differ on purpose (the seat is implied).
            if let flaw, !golden.flaw.contains("ledger.sh") {
                #expect(flaw == golden.flaw, "line \(index)")
            }
            var told: [String] = []
            if flaw == nil, golden.flaw.isEmpty {
                accepted += 1
                told = ledger.apply(line).map(\.seat).sorted()
            }
            #expect(told == golden.told, "line \(index)")
            let unit = ledger.units[line.unit]
            #expect((unit.map { ledger.phase($0) } ?? "") == golden.phase, "line \(index)")
            #expect((unit.map { ledger.waitsOn($0) } ?? []) == golden.waits, "line \(index)")
        }
        #expect(accepted == 85)
    }

    /// A ledger of a unit built by A, checked by B and C, with nobody landing it.
    static func reportUnit() -> VmuxLedger {
        var ledger = VmuxLedger(lead: "VMUX-LEAD")
        _ = ledger.apply(VmuxLedgerLine(when: "2026-12-06T12:00:00Z", unit: "u", seat: "VMUX-LEAD", event: "spec", digest: "-", proof: "-", note: "builder=A checkers=B,C lander=- report"))
        _ = ledger.apply(VmuxLedgerLine(when: "2026-12-06T12:01:00Z", unit: "u", seat: "A", event: "start", digest: "-", proof: "-", note: "-"))
        return ledger
    }

    @Test("Counter-examples: staged without a hash, a verdict by a non-checker or on another hash are refused")
    func ledgerRefusals() {
        var ledger = Self.reportUnit()
        let noHash = VmuxLedgerLine(when: "2026-12-06T12:02:00Z", unit: "u", seat: "A", event: "staged", digest: "-", proof: "-", note: "-")
        #expect(ledger.refusal(noHash) == "staged needs the exact hash (7 to 64 hex digits, lower case)")
        let staged = VmuxLedgerLine(when: "2026-12-06T12:02:00Z", unit: "u", seat: "A", event: "staged", digest: "abc1234", proof: "-", note: "-")
        #expect(ledger.refusal(staged) == nil)
        let told = ledger.apply(staged).map(\.seat)
        #expect(told == ["B", "C"])
        let stranger = VmuxLedgerLine(when: "2026-12-06T12:03:00Z", unit: "u", seat: "D", event: "cleared", digest: "abc1234", proof: "-", note: "-")
        #expect(ledger.refusal(stranger)?.hasPrefix("D is not a checker of unit u") == true)
        let otherHash = VmuxLedgerLine(when: "2026-12-06T12:03:00Z", unit: "u", seat: "B", event: "cleared", digest: "fff9999", proof: "-", note: "-")
        #expect(ledger.refusal(otherHash) == "unit u is staged at abc1234, not fff9999: a verdict is on the staged hash")
    }

    @Test("A unit with no lander closes when every checker cleared the staged hash, and tells its builder")
    func ledgerClosesOnLastClear() {
        var ledger = Self.reportUnit()
        _ = ledger.apply(VmuxLedgerLine(when: "2026-12-06T12:02:00Z", unit: "u", seat: "A", event: "staged", digest: "abc1234", proof: "-", note: "-"))
        #expect(ledger.apply(VmuxLedgerLine(when: "2026-12-06T12:03:00Z", unit: "u", seat: "B", event: "cleared", digest: "abc1234", proof: "-", note: "-")).isEmpty)
        let told = ledger.apply(VmuxLedgerLine(when: "2026-12-06T12:04:00Z", unit: "u", seat: "C", event: "cleared", digest: "abc1234", proof: "-", note: "-"))
        #expect(told.map(\.seat) == ["A"])
        #expect(ledger.units["u"]?.closed == "done")
    }

    @Test("Counter-example: a hold is not carried to a new staged hash; every checker is asked again")
    func ledgerRestageVoidsVerdicts() {
        var ledger = Self.reportUnit()
        _ = ledger.apply(VmuxLedgerLine(when: "2026-12-06T12:02:00Z", unit: "u", seat: "A", event: "staged", digest: "abc1234", proof: "-", note: "-"))
        _ = ledger.apply(VmuxLedgerLine(when: "2026-12-06T12:03:00Z", unit: "u", seat: "C", event: "cleared", digest: "abc1234", proof: "-", note: "-"))
        let held = ledger.apply(VmuxLedgerLine(when: "2026-12-06T12:04:00Z", unit: "u", seat: "B", event: "held", digest: "abc1234", proof: "-", note: "test fails"))
        #expect(held.map(\.seat) == ["A"])
        #expect(ledger.units["u"].map { ledger.phase($0) } == "held")
        let again = ledger.apply(VmuxLedgerLine(when: "2026-12-06T12:05:00Z", unit: "u", seat: "A", event: "staged", digest: "fff9999", proof: "-", note: "-"))
        #expect(again.map(\.seat) == ["B", "C"])
        #expect(ledger.units["u"].map { ledger.waitsOn($0) } == ["B", "C"])
    }

    // MARK: Account rule

    static let now: Double = 1_000_000
    static let day: Double = 86_400

    /// A state where each account has one 7-day window `used` that resets `resetIn` from now.
    static func accounts(_ windows: [String: (used: Double, resetIn: Double)]) -> ClaudeAccountState {
        var state = ClaudeAccountState()
        for (id, window) in windows {
            let reading = ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [ClaudeUsageWindow(kind: "seven_day", utilization: window.used, resetsAt: now + window.resetIn)])
            state.slots[id] = ClaudeAccountSlotState(reading: reading, readAt: now)
        }
        return state
    }

    @Test("Team rule: the soonest reset with room wins, even with little headroom, where Vmux's own pick differs")
    func accountRuleSoonestReset() {
        let pool = ["1", "2"].map { ClaudeAccount(id: $0, directory: "/slots/\($0)") }
        let state = Self.accounts(["1": (0.90, 1 * Self.day), "2": (0.20, 5 * Self.day)])
        let picker = ClaudeAccountPicker()
        #expect(picker.soonestResetWithRoom(from: pool, state: state, now: Self.now, ceiling: 0.95)?.id == "1")
        #expect(picker.pick(from: pool, state: state, now: Self.now)?.id == "2")
    }

    @Test("Counter-example: an account at the ceiling is skipped even when it resets first; none left gives nil")
    func accountRuleSkipsFull() {
        let pool = ["1", "2"].map { ClaudeAccount(id: $0, directory: "/slots/\($0)") }
        let picker = ClaudeAccountPicker()
        let one = Self.accounts(["1": (0.95, 1 * Self.day), "2": (0.50, 5 * Self.day)])
        #expect(picker.soonestResetWithRoom(from: pool, state: one, now: Self.now, ceiling: 0.95)?.id == "2")
        let both = Self.accounts(["1": (0.99, 1 * Self.day), "2": (0.96, 5 * Self.day)])
        #expect(picker.soonestResetWithRoom(from: pool, state: both, now: Self.now, ceiling: 0.95) == nil)
        #expect(picker.soonestResetWithRoom(from: pool, state: one, now: Self.now, ceiling: 0.95, excluding: ["2"]) == nil)
    }

    @Test("Equal resets: more headroom wins")
    func accountRuleTieBreak() {
        let pool = ["1", "2"].map { ClaudeAccount(id: $0, directory: "/slots/\($0)") }
        let state = Self.accounts(["1": (0.70, 2 * Self.day), "2": (0.30, 2 * Self.day)])
        #expect(ClaudeAccountPicker().soonestResetWithRoom(from: pool, state: state, now: Self.now, ceiling: 0.95)?.id == "2")
    }

    // MARK: Close guard

    static let lines = [
        VmuxLedgerLine(when: "2026-12-06T12:00:00Z", unit: "u", seat: "VMUX-LEAD", event: "spec", digest: "-", proof: "-", note: "builder=A checkers=B lander=- report"),
        VmuxLedgerLine(when: "2026-12-06T12:01:00Z", unit: "u", seat: "A", event: "start", digest: "-", proof: "-", note: "-"),
    ]

    @Test("Counter-examples: no handover, a handover older than the seat's last event, or an open unit refuse the close")
    func closeGuard() throws {
        let ledger = VmuxLedger.replay(Self.lines, lead: "VMUX-LEAD")
        let lastMove = try #require(VmuxTeamSeats.epoch("2026-12-06T12:01:00Z"))
        #expect(VmuxTeamSeats.closeRefusal(seat: "A", lines: Self.lines, ledger: ledger, handover: nil) == "A not closed: seats/A/HANDOVER.md is missing or empty")
        #expect(VmuxTeamSeats.closeRefusal(seat: "A", lines: Self.lines, ledger: ledger, handover: (10, lastMove - 5))?.contains("older than its last ledger event") == true)
        #expect(VmuxTeamSeats.closeRefusal(seat: "A", lines: Self.lines, ledger: ledger, handover: (10, lastMove + 5)) == "A not closed: unit u is open (started, waits on A)")
        #expect(VmuxTeamSeats.closeRefusal(seat: "B", lines: Self.lines, ledger: ledger, handover: (10, lastMove + 5)) == nil)
    }

    @Test("A seat whose unit was dropped and whose handover is newer may be closed")
    func closeAllowedAfterDrop() throws {
        let dropped = Self.lines + [VmuxLedgerLine(when: "2026-12-06T12:02:00Z", unit: "u", seat: "VMUX-LEAD", event: "dropped", digest: "-", proof: "-", note: "not needed")]
        let ledger = VmuxLedger.replay(dropped, lead: "VMUX-LEAD")
        let after = try #require(VmuxTeamSeats.epoch("2026-12-06T12:03:00Z"))
        #expect(VmuxTeamSeats.closeRefusal(seat: "A", lines: dropped, ledger: ledger, handover: (10, after)) == nil)
    }

    // MARK: Idle verdict

    @Test("Idle verdicts: silent, idle with an owed unit, free, gone, needs-you, working")
    func idleVerdicts() {
        let tenMinutes: Double = 600
        typealias Activity = VmuxTeamSeats.Activity
        #expect(VmuxTeamSeats.verdict(Activity(state: "working", quietSeconds: 1_200, owes: []), silentAfter: tenMinutes).word == "silent")
        #expect(VmuxTeamSeats.verdict(Activity(state: "working", quietSeconds: 30, owes: []), silentAfter: tenMinutes).word == "working")
        #expect(VmuxTeamSeats.verdict(Activity(state: "done", quietSeconds: 30, owes: ["u"]), silentAfter: tenMinutes).word == "idle")
        #expect(VmuxTeamSeats.verdict(Activity(state: "done", quietSeconds: 30, owes: []), silentAfter: tenMinutes).word == "free")
        #expect(VmuxTeamSeats.verdict(Activity(state: nil, quietSeconds: nil, owes: ["u"]), silentAfter: tenMinutes).word == "gone")
        #expect(VmuxTeamSeats.verdict(Activity(state: "needs-you", quietSeconds: 5, owes: []), silentAfter: tenMinutes).word == "needs-you")
        #expect(VmuxTeamSeats.verdict(Activity(state: "unknown", quietSeconds: nil, owes: []), silentAfter: tenMinutes).word == "silent")
    }

    // MARK: Config and registry

    @Test("The team file gives the lead, the folder, the model by role and the full-use ceiling")
    func configReads() {
        let text = """
        # comment
        [team]
        name = "Vmux team"   # the workspace
        folder = "~/Desktop/Projects/vmux-team"
        lead = "VMUX-LEAD"
        [models]
        builder = "claude claude-opus-5-5"      # Swift work
        cleaner = 'claude claude-sonnet-5-5'
        broken = "claude
        [accounts]
        full_use = 0.9
        fable_only = []
        """
        let config = VmuxTeamConfig.parse(text)
        #expect(config.name == "Vmux team")
        #expect(config.lead == "VMUX-LEAD")
        #expect(config.folder == ("~/Desktop/Projects/vmux-team" as NSString).expandingTildeInPath)
        #expect(config.model(role: "builder")?.model == "claude-opus-5-5")
        #expect(config.model(role: "cleaner")?.agent == "claude")
        #expect(config.model(role: "broken") == nil)
        #expect(config.model(role: "auditor") == nil)
        #expect(config.fullUse == 0.9)
    }

    @Test("The registry keeps a seat open until its close line, and a reopen replaces it")
    func registry() {
        let seat = VmuxTeamSeat(seat: "A", surfaceID: "S1", surfaceRef: "surface:1", role: "builder", model: "claude-opus-5-5", account: "2", session: "s1", openedAt: "2026-12-06T12:00:00Z")
        var text = seat.row(event: "open", when: "2026-12-06T12:00:00Z")
        #expect(VmuxTeamSeats.open(registry: text)["A"]?.surfaceRef == "surface:1")
        text += seat.row(event: "close", when: "2026-12-06T13:00:00Z")
        #expect(VmuxTeamSeats.open(registry: text)["A"] == nil)
        var again = seat
        again.surfaceRef = "surface:9"
        text += again.row(event: "open", when: "2026-12-06T14:00:00Z") + "garbage line\n"
        #expect(VmuxTeamSeats.open(registry: text)["A"]?.surfaceRef == "surface:9")
    }
}
