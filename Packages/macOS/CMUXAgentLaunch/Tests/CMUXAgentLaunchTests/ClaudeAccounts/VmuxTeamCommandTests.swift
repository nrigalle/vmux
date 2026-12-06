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

    @Test("No lead configured: the unit's opener answers its questions and lands it; nobody else may drop it")
    func ledgerWithoutLead() {
        var ledger = VmuxLedger(lead: nil)
        let spec = VmuxLedgerLine(when: "2026-12-06T12:00:00Z", unit: "u", seat: "OWNER", event: "spec", digest: "-", proof: "-", note: "builder=A checkers=- build")
        #expect(ledger.refusal(spec) == nil)
        _ = ledger.apply(spec)
        #expect(ledger.units["u"]?.lander == "OWNER")
        let staged = VmuxLedgerLine(when: "2026-12-06T12:01:00Z", unit: "u", seat: "A", event: "staged", digest: "abc1234", proof: "-", note: "no base needed")
        #expect(ledger.refusal(staged) == nil)
        #expect(ledger.apply(staged).map(\.seat) == ["OWNER"])
        let ask = VmuxLedgerLine(when: "2026-12-06T12:02:00Z", unit: "u", seat: "A", event: "decide", digest: "-", proof: "-", note: "which tree?")
        #expect(ledger.apply(ask).map(\.seat) == ["OWNER"])
        let stranger = VmuxLedgerLine(when: "2026-12-06T12:03:00Z", unit: "u", seat: "B", event: "decided", digest: "-", proof: "-", note: "this one")
        #expect(ledger.refusal(stranger) == "only OWNER writes decided")
        let drop = VmuxLedgerLine(when: "2026-12-06T12:03:00Z", unit: "u", seat: "B", event: "dropped", digest: "-", proof: "-", note: "mine now")
        #expect(ledger.refusal(drop) == "unit u is dropped by OWNER who opened it, not B")
    }

    @Test("Counter-example: a unit with after= cannot start before its blocker closes; then its builder is told it is ready")
    func ledgerAfterReady() {
        var ledger = VmuxLedger(lead: nil)
        let t = "2026-12-06T12:00:00Z"
        _ = ledger.apply(VmuxLedgerLine(when: t, unit: "base", seat: "O", event: "spec", digest: "-", proof: "-", note: "builder=A checkers=- lander=O first"))
        let dependent = VmuxLedgerLine(when: t, unit: "next", seat: "O", event: "spec", digest: "-", proof: "-", note: "builder=B checkers=- after=base second")
        #expect(ledger.refusal(dependent) == nil)
        _ = ledger.apply(dependent)
        #expect(ledger.readyUnits.map(\.name) == ["base"])
        let early = VmuxLedgerLine(when: t, unit: "next", seat: "B", event: "start", digest: "-", proof: "-", note: "-")
        #expect(ledger.refusal(early) == "unit next waits for base (spec): start it once that unit landed or is done")
        _ = ledger.apply(VmuxLedgerLine(when: t, unit: "base", seat: "A", event: "staged", digest: "abc1234", proof: "-", note: "-"))
        let landed = ledger.apply(VmuxLedgerLine(when: t, unit: "base", seat: "O", event: "landed", digest: "abc1234", proof: "-", note: "-"))
        #expect(landed.map(\.seat) == ["A", "B"])
        #expect(landed.last?.text.hasPrefix("unit next is ready") == true)
        #expect(ledger.refusal(early) == nil)
        #expect(ledger.readyUnits.map(\.name) == ["next"])
        let selfWait = VmuxLedgerLine(when: t, unit: "loop", seat: "O", event: "spec", digest: "-", proof: "-", note: "builder=A checkers=- after=loop")
        #expect(ledger.refusal(selfWait) == "after=loop: a unit waits only for other units")
    }

    @Test("Counter-example (TEAM-REVIEW 6): u1 after=u2 then u2 after=u1 is a cycle nobody could start; the second spec is refused")
    func ledgerAfterCycle() {
        var ledger = VmuxLedger(lead: nil)
        let t = "2026-12-06T12:00:00Z"
        // The reviewer's inputs: seat O opens both, each waiting for the other.
        let one = VmuxLedgerLine(when: t, unit: "u1", seat: "O", event: "spec", digest: "-", proof: "-", note: "builder=A checkers=B lander=- after=u2 one")
        #expect(ledger.refusal(one) == nil)
        _ = ledger.apply(one)
        let two = VmuxLedgerLine(when: t, unit: "u2", seat: "O", event: "spec", digest: "-", proof: "-", note: "builder=B checkers=A lander=- after=u1 two")
        #expect(ledger.refusal(two) == "after= makes a cycle u2 -> u1 -> u2: no unit of it could ever start")
        // A longer loop through a third unit, and a chain that ends at a closed unit, too.
        let three = VmuxLedgerLine(when: t, unit: "u3", seat: "O", event: "spec", digest: "-", proof: "-", note: "builder=B checkers=A lander=- after=u1 three")
        #expect(ledger.refusal(three) == nil)
        _ = ledger.apply(three)
        let back = VmuxLedgerLine(when: t, unit: "u2", seat: "O", event: "spec", digest: "-", proof: "-", note: "builder=B checkers=A lander=- after=u3 two")
        #expect(ledger.refusal(back) == "after= makes a cycle u2 -> u3 -> u1 -> u2: no unit of it could ever start")
        _ = ledger.apply(VmuxLedgerLine(when: t, unit: "u1", seat: "O", event: "dropped", digest: "-", proof: "-", note: "gone"))
        #expect(ledger.refusal(two) == nil)
        #expect(ledger.specSeats(two) == ["B", "A"])
        #expect(ledger.specSeats(VmuxLedgerLine(when: t, unit: "u4", seat: "O", event: "spec", digest: "-", proof: "-", note: "builder=C checkers=- x")) == ["C", "O"])
    }

    @Test("Counter-example (TEAM-REVIEW 6): a seat whose last registry line is close is closed; opened again, it is not")
    func closedSeats() {
        let open = "t\tB\topen\tW\tS\tsurface:9\t-\tr\tm\t1\ts\tA\n"
        let close = open.replacingOccurrences(of: "\topen\t", with: "\tclose\t")
        #expect(VmuxTeamSeats.closed(registry: open + close) == ["B"])
        #expect(VmuxTeamSeats.closed(registry: open + close + open).isEmpty)
        #expect(VmuxTeamSeats.closed(registry: "bad line\n").isEmpty)
    }

    @Test("Counter-example (gate G3, TEAM-REVIEW 8): only the opener's pane closes a seat; the lead once the opener is closed")
    func lineageControl() {
        func seat(_ name: String, parent: String) -> VmuxTeamSeat {
            var made = VmuxTeamSeat(seat: name, workspaceID: "W", surfaceID: name, surfaceRef: name, stableSurfaceID: "-", role: "-", model: "m", account: "1", session: "s", openedAt: "t")
            made.parent = parent
            return made
        }
        let seats = ["A": seat("A", parent: "OWNER"), "B": seat("B", parent: "A"), "C": seat("C", parent: "OTHER"), "D": seat("D", parent: "-")]
        let closer = { (caller: String?, seat: String) in VmuxTeamSeats.closerRefusal(caller: caller, proven: true, seat: seat, seats: seats, lead: "OWNER") }
        #expect(closer("OWNER", "B") == "B was opened by A, not by OWNER: only A's pane closes it, or OWNER's once A is closed")
        #expect(closer("A", "B") == nil)
        #expect(closer("A", "C") == "C was opened by OTHER, not by A: only OTHER's pane closes it, or OWNER's once OTHER is closed")
        #expect(closer("B", "A") == "A was opened by OWNER, not by B: only OWNER's pane closes it")
        #expect(closer(nil, "C") == nil)
        #expect(closer("A", "D") == nil)
    }

    // MARK: Mailbox read mark

    @Test("Counter-example: a line delivered once is never pending again; new lines, or a cut mailbox, are")
    func mailboxReadMark() {
        #expect(VmuxTeamMailbox.lineCount("") == 0)
        #expect(VmuxTeamMailbox.lineCount("a\nb\n") == 2)
        #expect(VmuxTeamMailbox.lineCount("a\nb") == 2)
        typealias Position = VmuxTeamMailbox.Position
        let text = Array("one\ntwo\nthr".utf8)
        // Only complete lines count: the third, still being written, is not delivered half.
        let start = VmuxTeamMailbox.start(nil, device: 7, inode: 9, size: text.count)
        let end = VmuxTeamMailbox.advance(start, over: text)
        #expect(end == Position(lines: 2, inode: 9, device: 7, offset: 8))
        #expect(VmuxTeamMailbox.pending(from: start, to: end) == 1...2)
        #expect(VmuxTeamMailbox.pending(from: end, to: end) == nil)
        // Delivered through line 2 on this file: nothing pending until a line completes.
        #expect(VmuxTeamMailbox.start(end, device: 7, inode: 9, size: text.count) == end)
        let grown = VmuxTeamMailbox.advance(end, over: Array("thr\nfour\n".utf8))
        #expect(VmuxTeamMailbox.pending(from: end, to: grown) == 3...4)
        // Replaced (another inode) or cut (offset past the end): from the first line again.
        #expect(VmuxTeamMailbox.start(end, device: 7, inode: 10, size: 100) == Position(inode: 10, device: 7))
        #expect(VmuxTeamMailbox.start(end, device: 7, inode: 9, size: 3) == Position(inode: 9, device: 7))
        #expect(VmuxTeamMailbox.deliveryLine(seat: "A", mailbox: "/t/seats/A/MAILBOX.md", lines: 5...6, tag: "t1") == "You are A. Read lines 5 through 6 of /t/seats/A/MAILBOX.md. [t1]")
        #expect(VmuxTeamMailbox.deliveryLine(seat: "A", mailbox: "/m", lines: 3...3, tag: "t2") == "You are A. Read line 3 of /m. [t2]")
    }

    @Test("The checkpoint is the team scripts' own: confirmed and failed deliveries keep their keys and only theirs")
    func scriptsCheckpoint() throws {
        typealias Position = VmuxTeamMailbox.Position
        // As scripts/mark_read.sh writes it, plus a key the scripts' loader would refuse.
        let stored: [String: Any] = ["failures": 2, "attempt": NSNull(), "last_blocker": 5, "stray": 1,
                                     "confirmed": ["lines": 3, "inode": 9, "device": 7, "offset": 30]]
        #expect(VmuxTeamMailbox.confirmed(in: stored) == Position(lines: 3, inode: 9, device: 7, offset: 30))
        let end = Position(lines: 5, inode: 9, device: 7, offset: 50)
        let confirmed = VmuxTeamMailbox.confirming(stored, at: end, now: 100)
        #expect(Set(confirmed.keys) == ["failures", "attempt", "last_blocker", "last_attempt", "confirmed"])
        #expect(VmuxTeamMailbox.confirmed(in: confirmed) == end)
        #expect((confirmed["failures"] as? Int) == 0 && (confirmed["last_attempt"] as? Int) == 100 && confirmed["attempt"] is NSNull)
        let failed = VmuxTeamMailbox.failing(stored, now: 200)
        #expect(VmuxTeamMailbox.confirmed(in: failed) == VmuxTeamMailbox.confirmed(in: stored))
        #expect((failed["failures"] as? Int) == 3 && (failed["last_attempt"] as? Int) == 200 && failed["stray"] == nil)
        // A wake the sweep typed and has not confirmed.
        let attempt: [String: Any] = ["attempt": ["pid": "1", "words": "You are A. [m1]", "surface": "S", "end": end.json]]
        #expect(VmuxTeamMailbox.pendingAttempt(in: attempt)?.end == end)
        let data = try JSONSerialization.data(withJSONObject: confirmed)
        let back = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(VmuxTeamMailbox.confirmed(in: back) == end)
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

    @Test("Team rule = Vmux's own pick: the soonest reset with room wins, even with little headroom")
    func accountRuleSoonestReset() {
        let pool = ["1", "2"].map { ClaudeAccount(id: $0, directory: "/slots/\($0)") }
        let state = Self.accounts(["1": (0.90, 1 * Self.day), "2": (0.20, 5 * Self.day)])
        #expect(ClaudeAccountPicker.team(ceiling: 0.95).pick(from: pool, state: state, now: Self.now)?.id == "1")
        // One rule: the team's picker is Vmux's own with only its full mark set, so both choose alike.
        #expect(ClaudeAccountPicker().pick(from: pool, state: state, now: Self.now)?.id == "1")
        #expect(ClaudeAccountPicker.team(ceiling: 0.80).nearlyFull == 0.80)
    }

    @Test("Counter-example: an account at the ceiling is skipped even when it resets first; none left gives nil")
    func accountRuleSkipsFull() {
        let pool = ["1", "2"].map { ClaudeAccount(id: $0, directory: "/slots/\($0)") }
        let picker = ClaudeAccountPicker.team(ceiling: 0.95)
        let one = Self.accounts(["1": (0.95, 1 * Self.day), "2": (0.50, 5 * Self.day)])
        #expect(picker.pick(from: pool, state: one, now: Self.now)?.id == "2")
        let both = Self.accounts(["1": (0.99, 1 * Self.day), "2": (0.96, 5 * Self.day)])
        #expect(picker.pick(from: pool, state: both, now: Self.now) == nil)
        #expect(picker.pick(from: pool, state: one, now: Self.now, excluding: ["2"]) == nil)
        // A lower team ceiling keeps an account Vmux's default mark would still use.
        let mid = Self.accounts(["1": (0.85, 1 * Self.day), "2": (0.50, 5 * Self.day)])
        #expect(ClaudeAccountPicker.team(ceiling: 0.80).pick(from: pool, state: mid, now: Self.now)?.id == "2")
        #expect(ClaudeAccountPicker().pick(from: pool, state: mid, now: Self.now)?.id == "1")
    }

    @Test("Equal resets: more headroom wins")
    func accountRuleTieBreak() {
        let pool = ["1", "2"].map { ClaudeAccount(id: $0, directory: "/slots/\($0)") }
        let state = Self.accounts(["1": (0.70, 2 * Self.day), "2": (0.30, 2 * Self.day)])
        #expect(ClaudeAccountPicker.team(ceiling: 0.95).pick(from: pool, state: state, now: Self.now)?.id == "2")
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
        #expect(VmuxTeamSeats.closeRefusal(seat: "A", lines: Self.lines, ledger: ledger, handoff: nil)?.hasPrefix("A not closed: seats/A/HANDOFF.md is missing or empty") == true)
        #expect(VmuxTeamSeats.closeRefusal(seat: "A", lines: Self.lines, ledger: ledger, handoff: ("HANDOVER.md", 10, lastMove - 5))?.contains("older than its last ledger event") == true)
        #expect(VmuxTeamSeats.closeRefusal(seat: "A", lines: Self.lines, ledger: ledger, handoff: ("HANDOVER.md", 10, lastMove + 5)) == "A not closed: unit u is open (started, waits on A): clear, land or drop it first")
        #expect(VmuxTeamSeats.closeRefusal(seat: "B", lines: Self.lines, ledger: ledger, handoff: ("HANDOVER.md", 10, lastMove + 5)) == nil)
    }

    @Test("Counter-example (TEAM-REVIEW 7): a seat with an undelivered mailbox line is not closed")
    func closeRefusedWithUndeliveredMail() throws {
        let dropped = Self.lines + [VmuxLedgerLine(when: "2026-12-06T12:02:00Z", unit: "u", seat: "VMUX-LEAD", event: "dropped", digest: "-", proof: "-", note: "not needed")]
        let ledger = VmuxLedger.replay(dropped, lead: "VMUX-LEAD")
        let after = try #require(VmuxTeamSeats.epoch("2026-12-06T12:03:00Z"))
        #expect(VmuxTeamSeats.closeRefusal(seat: "A", lines: dropped, ledger: ledger, handoff: ("HANDOVER.md", 10, after), undelivered: 1...1)
            == "A not closed: mailbox line 1 not delivered yet (deliver them with cmux team deliver A, or mark them read)")
        #expect(VmuxTeamSeats.closeRefusal(seat: "A", lines: dropped, ledger: ledger, handoff: ("HANDOVER.md", 10, after), undelivered: 4...6)?.contains("mailbox lines 4-6") == true)
    }

    @Test("A seat whose unit was dropped and whose handover is newer may be closed")
    func closeAllowedAfterDrop() throws {
        let dropped = Self.lines + [VmuxLedgerLine(when: "2026-12-06T12:02:00Z", unit: "u", seat: "VMUX-LEAD", event: "dropped", digest: "-", proof: "-", note: "not needed")]
        let ledger = VmuxLedger.replay(dropped, lead: "VMUX-LEAD")
        let after = try #require(VmuxTeamSeats.epoch("2026-12-06T12:03:00Z"))
        #expect(VmuxTeamSeats.closeRefusal(seat: "A", lines: dropped, ledger: ledger, handoff: ("HANDOVER.md", 10, after)) == nil)
    }

    // MARK: Unit clocks

    @Test("Counter-example: a unit over first= or max= is stalled, but time the computer slept is not counted")
    func unitClocks() throws {
        let t0 = try #require(VmuxTeamSeats.epoch("2026-12-06T12:00:00Z"))
        let spec = VmuxLedgerLine(when: "2026-12-06T12:00:00Z", unit: "u", seat: "O", event: "spec", digest: "-", proof: "-", note: "builder=A checkers=- first=10 max=60 x")
        var ledger = VmuxLedger.replay([spec], lead: nil)
        let base = VmuxTeamSeats.ClockReading(at: t0 - 1, boot: 100, slept: 50)
        let awakeNow = VmuxTeamSeats.ClockReading(at: t0 + 15 * 60, boot: 100, slept: 50)
        #expect(VmuxTeamSeats.stalled(ledger: ledger, now: awakeNow, readings: [base]) == ["u: not started 15 min after its spec (first=10)"])
        // Ten of those fifteen minutes were slept: five awake, under first=10.
        let slept = VmuxTeamSeats.ClockReading(at: t0 + 15 * 60, boot: 100, slept: 50 + 600)
        #expect(VmuxTeamSeats.stalled(ledger: ledger, now: slept, readings: [base]).isEmpty)
        // Another boot: the counter restarted, the whole span counts.
        let rebooted = VmuxTeamSeats.ClockReading(at: t0 + 15 * 60, boot: 200, slept: 0)
        #expect(VmuxTeamSeats.stalled(ledger: ledger, now: rebooted, readings: [base]).count == 1)
        _ = ledger.apply(VmuxLedgerLine(when: "2026-12-06T12:05:00Z", unit: "u", seat: "A", event: "start", digest: "-", proof: "-", note: "-"))
        let late = VmuxTeamSeats.ClockReading(at: t0 + 70 * 60, boot: 100, slept: 50)
        #expect(VmuxTeamSeats.stalled(ledger: ledger, now: late, readings: [base]) == ["u: open 65 min since its start (max=60)"])
        #expect(VmuxTeamSeats.awake(from: t0, now: late, readings: []) == 70 * 60)
    }

    @Test("Counter-example (TEAM-REVIEW 10): a limit under a minute prints as given, first=0.05, never first=0")
    func clockMinutesAsGiven() throws {
        let t0 = try #require(VmuxTeamSeats.epoch("2026-12-06T12:00:00Z"))
        let spec = VmuxLedgerLine(when: "2026-12-06T12:00:00Z", unit: "u", seat: "O", event: "spec", digest: "-", proof: "-", note: "builder=A checkers=- first=0.05 x")
        let ledger = VmuxLedger.replay([spec], lead: nil)
        let now = VmuxTeamSeats.ClockReading(at: t0 + 30, boot: 100, slept: 0)
        #expect(VmuxTeamSeats.stalled(ledger: ledger, now: now, readings: []) == ["u: not started 0.5 min after its spec (first=0.05)"])
        #expect(VmuxTeamSeats.minutes(12.5) == "12.5" && VmuxTeamSeats.minutes(12.5, measured: true) == "12" && VmuxTeamSeats.minutes(3) == "3")
    }

    // MARK: Open gate

    @Test("Counter-examples: a seat does not open below 15 GiB free disk, at or under the memory floor now or in the trend, or on a missing reading")
    func openGate() {
        let open = { (live: Int?, trend: [Int]?, disk: Double?) in
            VmuxTeamLaunch.openRefusal(liveFree: live, trend: trend, memoryFloor: 45, freeDiskGiB: disk, diskFloorGiB: 15)
        }
        #expect(open(60, [50, 61], 67) == nil)
        #expect(open(60, [], 67) == nil)
        #expect(open(60, [50, 61], 14.9) == "14.9 GiB of disk free, below the 15 GiB floor: free space first")
        #expect(open(45, [], 67) == "free memory 45 % now; it must be above the 45 % floor (team.toml [watch] open_floor_percent, default 10; [floors] memory_percent overrides it)")
        #expect(open(60, [50, 40], 67) == "free memory 60 % now, lowest of the last 2 readings 40 %; it must be above the 45 % floor (team.toml [watch] open_floor_percent, default 10; [floors] memory_percent overrides it)")
        #expect(open(nil, [], 67)?.contains("could not be read") == true)
        #expect(open(60, nil, 67)?.contains("trend log could not be read") == true)
        #expect(open(60, [], nil) == "the free disk could not be read")
        // A team may raise the disk floor, never lower it under the owner's 15 GiB.
        #expect(VmuxTeamConfig.parse("[watch]\nopen_min_free_disk_gib = 5\n").diskFloorGiB == 15)
        #expect(VmuxTeamConfig.parse("[watch]\nopen_min_free_disk_gib = 40\n").diskFloorGiB == 40)
        #expect(VmuxTeamConfig.parse("[watch]\nopen_floor_percent = 30\nopen_floor_readings = 3\n").memoryFloor == 30)
    }

    @Test("Counter-example (TEAM-REVIEW round 2 note): with no open_floor_percent the floor is 10 %, and a refusal says how to set it")
    func openMemoryFloorDefault() {
        #expect(VmuxTeamConfig.parse("[team]\nlead = \"L\"\n").memoryFloor == 10)
        let refusal = VmuxTeamLaunch.openRefusal(liveFree: 8, trend: [], memoryFloor: 10, freeDiskGiB: 67, diskFloorGiB: 15)
        #expect(refusal == "free memory 8 % now; it must be above the 10 % floor (team.toml [watch] open_floor_percent, default 10; [floors] memory_percent overrides it)")
    }

    // MARK: Caller proof

    /// A pane process chain as Vmux starts it: the agent's tool shell (no terminal), the agent
    /// (readable, names its pane), `sh` and `login` (unreadable), then the app.
    private func chain(agent: String?, terminal: String? = "ttys008", app: Int32 = 700, below: [VmuxTeamCallerProof.Ancestor] = []) -> [VmuxTeamCallerProof.Ancestor] {
        below + [
            .init(pid: 10, surface: nil, terminal: nil),
            .init(pid: 11, surface: agent, terminal: terminal),
            .init(pid: 12, surface: nil, terminal: terminal),
            .init(pid: 13, surface: nil, terminal: terminal),
            .init(pid: app, surface: nil, terminal: nil),
        ]
    }

    @Test("Counter-example (TEAM-REVIEW round 2, HIGH): a respawned pane has no terminal in the tree; its agent's own environment proves it")
    func callerProvenByTheAgentsEnvironment() {
        let tree = [VmuxTeamCallerProof.Pane(surface: "P1S", title: "P1", tty: ""), .init(surface: "XS", title: "X", tty: "")]
        #expect(VmuxTeamCallerProof.pane(ancestors: chain(agent: "p1s"), app: 700, terminal: "ttys008", panes: tree) == .pane("P1S"))
        // A process started under X's agent with P1's id is not P1: the topmost one decides.
        let forged = chain(agent: "XS", below: [.init(pid: 9, surface: "P1S", terminal: nil)])
        #expect(VmuxTeamCallerProof.pane(ancestors: forged, app: 700, terminal: "ttys008", panes: tree) == .pane("XS"))
        // A chain that does not reach the app (detached, adopted by launchd) proves nothing.
        let detached = [VmuxTeamCallerProof.Ancestor(pid: 9, surface: "P1S", terminal: nil), .init(pid: 1, surface: nil, terminal: nil)]
        #expect(VmuxTeamCallerProof.pane(ancestors: detached, app: 700, terminal: nil, panes: tree)
            == .unproven("this command does not run under the app, and it has no terminal"))
        #expect(VmuxTeamCallerProof.pane(ancestors: chain(agent: "P1S"), app: nil, terminal: "ttys008", panes: tree)
            == .unproven("the app's process is not known, and no pane has its terminal ttys008"))
        // An id the tree does not show falls back to the terminal.
        let gone = [VmuxTeamCallerProof.Pane(surface: "XS", title: "X", tty: "ttys008")]
        #expect(VmuxTeamCallerProof.pane(ancestors: chain(agent: "P1S"), app: 700, terminal: "ttys008", panes: gone) == .pane("XS"))
    }

    @Test("Counter-example: the tree's terminal for the proven pane cross-checks the agent's; a mismatch is refused, a missing one is not")
    func callerTerminalCrossCheck() {
        let tree = [VmuxTeamCallerProof.Pane(surface: "P1S", title: "P1", tty: "ttys008")]
        #expect(VmuxTeamCallerProof.pane(ancestors: chain(agent: "P1S", terminal: "ttys010"), app: 700, terminal: "ttys010", panes: tree)
            == .refused("process 11 above this command names pane P1, whose terminal is ttys008 in the app's tree, but it runs on ttys010"))
        #expect(VmuxTeamCallerProof.pane(ancestors: chain(agent: "P1S", terminal: nil), app: 700, terminal: nil, panes: tree) == .pane("P1S"))
        #expect(VmuxTeamCallerProof.pane(ancestors: chain(agent: "P1S"), app: 700, terminal: "ttys008", panes: tree) == .pane("P1S"))
    }

    @Test("Counter-example (TEAM-REVIEW round 2, LOW): one terminal named by two panes is refused by name unless an agent names the pane")
    func callerTerminalNamedTwice() {
        let tree = [VmuxTeamCallerProof.Pane(surface: "XS", title: "X", tty: "ttys019"), .init(surface: "AS", title: "A", tty: "ttys019")]
        let noAgent = [VmuxTeamCallerProof.Ancestor(pid: 700, surface: nil, terminal: nil)]
        #expect(VmuxTeamCallerProof.pane(ancestors: noAgent, app: 700, terminal: "ttys019", panes: tree)
            == .refused("terminal ttys019 is named by 2 panes (X, A) and no process above this command names its pane: which one runs this command is not proven"))
        #expect(VmuxTeamCallerProof.pane(ancestors: chain(agent: "AS", terminal: "ttys019"), app: 700, terminal: "ttys019", panes: tree) == .pane("AS"))
        let one = [VmuxTeamCallerProof.Pane(surface: "AS", title: "", tty: "ttys019")]
        #expect(VmuxTeamCallerProof.pane(ancestors: noAgent, app: 700, terminal: "ttys019", panes: one) == .pane("AS"))
    }

    @Test("Counter-example (TEAM-REVIEW 9): the idle gate is off unless the team opts in; the start command exports it only then")
    func idleGateOptIn() {
        #expect(VmuxTeamConfig.parse("[team]\nname = \"t\"\n").idleGate == false)
        #expect(VmuxTeamConfig.parse("[watch]\nidle_gate = true\n").idleGate == true)
        let off = VmuxTeamLaunch.innerCommand(folder: "/t", seat: "A", model: "m", prompt: "p", account: nil, teamBin: nil)
        let on = VmuxTeamLaunch.innerCommand(folder: "/t", seat: "A", model: "m", prompt: "p", account: nil, teamBin: nil, idleGate: true)
        #expect(!off.contains("CMUX_TEAM_IDLE_GATE") && on.contains("export CMUX_TEAM_IDLE_GATE=1; "))
    }

    // MARK: Idle gate

    @Test("Counter-example: a builder whose unit has no staged or held event is refused idle once, then let go")
    func idleGateOnce() {
        var ledger = VmuxLedger.replay(Self.lines, lead: "VMUX-LEAD")
        let gate = VmuxTeamSeats.idleGate(seat: "A", ledger: ledger, gated: [])
        #expect(gate?.unit == "u")
        #expect(gate?.reason.hasPrefix("unit u is still open on you (started)") == true)
        #expect(VmuxTeamSeats.idleGate(seat: "A", ledger: ledger, gated: ["u"]) == nil)
        #expect(VmuxTeamSeats.idleGate(seat: "B", ledger: ledger, gated: []) == nil)
        _ = ledger.apply(VmuxLedgerLine(when: "2026-12-06T12:05:00Z", unit: "u", seat: "A", event: "staged", digest: "abc1234", proof: "-", note: "-"))
        #expect(VmuxTeamSeats.idleGate(seat: "A", ledger: ledger, gated: []) == nil)
    }

    // MARK: Idle verdict

    @Test("Idle verdicts: silent, idle with an owed unit, free, stopped, blocked, working")
    func idleVerdicts() {
        let tenMinutes: Double = 600
        typealias Activity = VmuxTeamSeats.Activity
        #expect(VmuxTeamSeats.verdict(Activity(state: "working", quietSeconds: 1_200, owes: []), silentAfter: tenMinutes).word == "silent")
        #expect(VmuxTeamSeats.verdict(Activity(state: "working", quietSeconds: 30, owes: []), silentAfter: tenMinutes).word == "working")
        #expect(VmuxTeamSeats.verdict(Activity(state: "done", quietSeconds: 30, owes: ["u"]), silentAfter: tenMinutes).word == "idle")
        #expect(VmuxTeamSeats.verdict(Activity(state: "done", quietSeconds: 30, owes: []), silentAfter: tenMinutes).word == "free")
        #expect(VmuxTeamSeats.verdict(Activity(state: nil, quietSeconds: nil, owes: ["u"]), silentAfter: tenMinutes).word == "stopped")
        #expect(VmuxTeamSeats.verdict(Activity(state: "needs-you", quietSeconds: 5, owes: []), silentAfter: tenMinutes).word == "blocked")
        #expect(VmuxTeamSeats.verdict(Activity(state: "unknown", quietSeconds: nil, owes: []), silentAfter: tenMinutes).word == "silent")
    }

    // MARK: Launch command

    /// Runs a seat's start command in `/bin/sh` with a fake wrapper shim that prints its argv
    /// and the seat's variables; returns the exit status and what it printed.
    static func runStart(shim: Bool, account: ClaudeAccount?) throws -> (status: Int32, output: String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("team-launch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = dir.appendingPathComponent("claude-shim")
        try "#!/bin/sh\necho \"pwd=$(pwd -P) seat=$TEAM_SEAT account=${VMUX_CLAUDE_ACCOUNT:-none} slot=${CLAUDE_SECURESTORAGE_CONFIG_DIR:-none}\"\nfor a in \"$@\"; do echo \"arg=$a\"; done\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let folder = dir.resolvingSymlinksInPath().path
        let command = VmuxTeamLaunch.startCommand(folder: folder, seat: "SEAT-1", model: "claude-opus-5-5", prompt: VmuxTeamLaunch.prompt(seat: "SEAT-1", brief: folder + "/briefs/SEAT-1.md", rules: nil, mailbox: folder + "/seats/SEAT-1/MAILBOX.md"), account: account, teamBin: nil)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        // A plain POSIX login shell: the test never reads the person's own shell setup.
        var environment = ["SHELL": "/bin/sh", "PATH": "/usr/bin:/bin", "HOME": dir.path]
        if shim { environment["CMUX_CLAUDE_WRAPPER_SHIM"] = fake.path }
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (process.terminationStatus, output)
    }

    @Test("The start command runs the wrapper shim in the team folder with the model, the brief and the account, and no --session-id")
    func launchThroughShim() throws {
        let run = try Self.runStart(shim: true, account: ClaudeAccount(id: "3", directory: "/slots/3"))
        #expect(run.status == 0, "\(run.output)")
        let lines = run.output.split(separator: "\n").map(String.init)
        #expect(lines.first?.hasSuffix("seat=SEAT-1 account=3 slot=/slots/3") == true, "\(run.output)")
        #expect(Array(lines.dropFirst().prefix(3)) == ["arg=--model", "arg=claude-opus-5-5", "arg=--dangerously-skip-permissions"])
        #expect(lines.last?.hasPrefix("arg=You are the seat SEAT-1 of the team. Read ") == true)
        #expect(!run.output.contains("--session-id"))
        #expect(lines.count == 5)
    }

    @Test("Counter-example: a pane without the wrapper shim does not start Claude at all")
    func launchRefusedWithoutShim() throws {
        let run = try Self.runStart(shim: false, account: nil)
        #expect(run.status != 0)
        #expect(run.output.contains("no wrapper shim in this pane"))
        #expect(!run.output.contains("arg="))
    }

    // MARK: Antigravity (agy) seats

    /// Runs an agy seat's start command in `/bin/sh` with a fake agy shim that prints its argv and
    /// the seat's variables; returns the exit status and what it printed.
    /// With `workdir`, the seat works in the team folder's `work` subfolder (`--cwd`).
    static func runAgyStart(shim: Bool, workdir: Bool = false) throws -> (status: Int32, output: String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("team-agy-launch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = dir.appendingPathComponent("agy-shim")
        try "#!/bin/sh\necho \"pwd=$(pwd -P) seat=$TEAM_SEAT real=${CMUX_CUSTOM_ANTIGRAVITY_PATH:-none} account=${VMUX_CLAUDE_ACCOUNT:-none}\"\nfor a in \"$@\"; do echo \"arg=$a\"; done\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let folder = dir.resolvingSymlinksInPath().path
        let prompt = VmuxTeamLaunch.prompt(seat: "AGY-1", brief: folder + "/briefs/AGY-1.md", rules: nil, mailbox: folder + "/seats/AGY-1/MAILBOX.md")
        let work = workdir ? folder + "/work" : nil
        if let work { try FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true) }
        let command = VmuxTeamLaunch.agyStartCommand(folder: folder, seat: "AGY-1", model: "gemini-4-neon-low", prompt: prompt, agyPath: "/opt/homebrew/bin/agy",
                                                     teamBin: nil, workdir: work)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        var environment = ["SHELL": "/bin/sh", "PATH": "/usr/bin:/bin", "HOME": dir.path]
        if shim { environment["CMUX_AGY_WRAPPER_SHIM"] = fake.path }
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (process.terminationStatus, output.replacingOccurrences(of: folder, with: "<team>"))
    }

    @Test("An agy seat starts through the agy shim in the team folder: model, folder trusted for the session, brief as first prompt, real agy, no Claude account")
    func agyLaunchThroughShim() throws {
        let run = try Self.runAgyStart(shim: true)
        #expect(run.status == 0, "\(run.output)")
        let lines = run.output.split(separator: "\n").map(String.init)
        #expect(lines.first?.hasSuffix("<team> seat=AGY-1 real=/opt/homebrew/bin/agy account=none") == true, "\(run.output)")
        #expect(Array(lines.dropFirst().prefix(6)) == ["arg=--model", "arg=gemini-4-neon-low", "arg=--dangerously-skip-permissions",
                                                       "arg=--settings", "arg={\"trustedWorkspaces\":[\"<team>\"]}", "arg=-i"])
        #expect(lines.last?.hasPrefix("arg=You are the seat AGY-1 of the team. Read ") == true)
        #expect(lines.count == 8)
    }

    @Test("An agy seat with a work folder (--cwd, or a store team's default) runs there and trusts it and the team folder")
    func agyLaunchInWorkFolder() throws {
        let run = try Self.runAgyStart(shim: true, workdir: true)
        #expect(run.status == 0, "\(run.output)")
        let lines = run.output.split(separator: "\n").map(String.init)
        #expect(lines.first?.hasSuffix("<team>/work seat=AGY-1 real=/opt/homebrew/bin/agy account=none") == true, "\(run.output)")
        #expect(lines.dropFirst(5).first == "arg={\"trustedWorkspaces\":[\"<team>/work\",\"<team>\"]}")
    }

    @Test("Counter-example: a pane without the agy shim does not start agy at all")
    func agyLaunchRefusedWithoutShim() throws {
        let run = try Self.runAgyStart(shim: false)
        #expect(run.status != 0)
        #expect(run.output.contains("no agy wrapper shim in this pane"))
        #expect(!run.output.contains("arg="))
    }

    @Test("agy's prompt history proves the brief only by an exact prompt written since the launch")
    func agyHistoryProof() {
        let brief = "You are the seat AGY-1 of the team. Read /t/briefs/AGY-1.md, then follow the brief."
        let since = 1_796_573_955.0
        let row = { (text: String, ms: Double) -> String in
            let object: [String: Any] = ["display": text, "timestamp": Int(ms), "workspace": "/t"]
            return String(decoding: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), as: UTF8.self)
        }
        #expect(VmuxTeamLaunch.agyHistoryHolds(prompt: brief, since: since, lines: [row(brief, since * 1000 + 357)]))
        // Counter-examples: the same brief sent before this launch, another text, a broken line.
        #expect(!VmuxTeamLaunch.agyHistoryHolds(prompt: brief, since: since, lines: [row(brief, since * 1000 - 5000)]))
        #expect(!VmuxTeamLaunch.agyHistoryHolds(prompt: brief, since: since, lines: [row(brief + " more", since * 1000 + 357)]))
        #expect(!VmuxTeamLaunch.agyHistoryHolds(prompt: brief, since: since, lines: ["{\"display\": ", ""]))
        #expect(VmuxTeamLaunch.agyHistoryPath(home: "/Users/x") == "/Users/x/.gemini/antigravity-cli/history.jsonl")
    }

    // MARK: Config and registry

    @Test("The team file gives the lead, the folder, the model by role and the full-use ceiling")
    func configReads() {
        let text = """
        # comment
        [team]
        name = "Vmux team"   # the workspace
        folder = "~/teams/demo"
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
        #expect(VmuxTeamConfig.parse("[models]\n").lead == nil)
        #expect(config.folder == ("~/teams/demo" as NSString).expandingTildeInPath)
        #expect(config.model(role: "builder")?.model == "claude-opus-5-5")
        #expect(config.model(role: "cleaner")?.agent == "claude")
        #expect(config.model(role: "broken") == nil)
        #expect(config.model(role: "auditor") == nil)
        #expect(config.fullUse == 0.9)
    }

    @Test("The registry keeps a seat open until its close line, and a reopen replaces it")
    func registry() {
        let seat = VmuxTeamSeat(seat: "A", workspaceID: "W1", surfaceID: "S1", surfaceRef: "surface:1", stableSurfaceID: "T1", role: "builder", model: "claude-opus-5-5", account: "2", session: "s1", openedAt: "2026-12-06T12:00:00Z")
        var text = seat.row(event: "open", when: "2026-12-06T12:00:00Z")
        #expect(VmuxTeamSeats.open(registry: text)["A"]?.surfaceRef == "surface:1")
        text += seat.row(event: "close", when: "2026-12-06T13:00:00Z")
        #expect(VmuxTeamSeats.open(registry: text)["A"] == nil)
        var again = seat
        again.parent = "OWNER"
        again.surfaceRef = "surface:9"
        text += again.row(event: "open", when: "2026-12-06T14:00:00Z") + "garbage line\n"
        #expect(VmuxTeamSeats.open(registry: text)["A"]?.surfaceRef == "surface:9")
        #expect(VmuxTeamSeats.open(registry: text)["A"]?.parent == "OWNER")
    }
}
