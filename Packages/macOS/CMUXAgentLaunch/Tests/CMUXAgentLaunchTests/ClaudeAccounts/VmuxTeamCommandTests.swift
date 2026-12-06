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

    @Test("Counter-example: a seat controls only the panes it opened and their descendants")
    func lineageControl() {
        func seat(_ name: String, parent: String) -> VmuxTeamSeat {
            var made = VmuxTeamSeat(seat: name, workspaceID: "W", surfaceID: name, surfaceRef: name, stableSurfaceID: "-", role: "-", model: "m", account: "1", session: "s", openedAt: "t")
            made.parent = parent
            return made
        }
        let seats = ["A": seat("A", parent: "OWNER"), "B": seat("B", parent: "A"), "C": seat("C", parent: "OTHER"), "D": seat("D", parent: "-")]
        #expect(VmuxTeamSeats.controlRefusal(caller: "OWNER", seat: "B", seats: seats) == nil)
        #expect(VmuxTeamSeats.controlRefusal(caller: "A", seat: "B", seats: seats) == nil)
        #expect(VmuxTeamSeats.controlRefusal(caller: "A", seat: "C", seats: seats) == "C was opened by OTHER, not by A or a seat it opened")
        #expect(VmuxTeamSeats.controlRefusal(caller: "B", seat: "A", seats: seats) == "A was opened by OWNER, not by B or a seat it opened")
        #expect(VmuxTeamSeats.controlRefusal(caller: nil, seat: "C", seats: seats) == nil)
        #expect(VmuxTeamSeats.controlRefusal(caller: "A", seat: "D", seats: seats) == nil)
    }

    // MARK: Mailbox read mark

    @Test("Counter-example: a line delivered once is never pending again; new lines, or a cut mailbox, are")
    func mailboxReadMark() {
        #expect(VmuxTeamMailbox.lineCount("") == 0)
        #expect(VmuxTeamMailbox.lineCount("a\nb\n") == 2)
        #expect(VmuxTeamMailbox.lineCount("a\nb") == 2)
        #expect(VmuxTeamMailbox.pending(lineCount: 4, delivered: 0) == 1...4)
        #expect(VmuxTeamMailbox.pending(lineCount: 4, delivered: 4) == nil)
        #expect(VmuxTeamMailbox.pending(lineCount: 6, delivered: 4) == 5...6)
        #expect(VmuxTeamMailbox.pending(lineCount: 2, delivered: 4) == 1...2)
        #expect(VmuxTeamMailbox.mark(nil) == 0)
        #expect(VmuxTeamMailbox.mark("7\n") == 7)
        #expect(VmuxTeamMailbox.mark("-3") == 0)
        #expect(VmuxTeamMailbox.deliveryLine(seat: "A", mailbox: "/t/seats/A/MAILBOX.md", lines: 5...6, tag: "t1") == "You are A. Read lines 5 through 6 of /t/seats/A/MAILBOX.md. [t1]")
        #expect(VmuxTeamMailbox.deliveryLine(seat: "A", mailbox: "/m", lines: 3...3, tag: "t2") == "You are A. Read line 3 of /m. [t2]")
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
        #expect(VmuxTeamConfig.parse("[models]\n").lead == nil)
        #expect(config.folder == ("~/Desktop/Projects/vmux-team" as NSString).expandingTildeInPath)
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
