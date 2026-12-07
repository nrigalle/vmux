import CMUXAgentLaunch
import Foundation
import Testing

/// Unit 5 of the team design (DESIGN.md §1 App 1-2, §3 G5, §4 row 5): seat states from recorded
/// hook sequences, the wake rule, and a restored seat's identity. Each test names the
/// counter-example it must catch. CPU only: string and file work on a scratch root, never the
/// real ~/.vmux (a GPU has nothing to do here). Whole suite well under a second.
@Suite("VmuxTeamNotifier")
struct VmuxTeamNotifierTests {
    // MARK: Recorded hook sequences

    /// Journal rows recorded by the tagged apps of units 1 and 2 (agent-journal-...build.{1,2}
    /// .sqlite3, one surface each, session ids cut to 8 characters): sequence, occurred ms,
    /// kind, native event, pending work, declared phase, detail, session, subagent.
    /// A Claude helper, unit 2 live check (surface 709AAB67): woken twice, idle after each turn.
    static let claudeHelper = """
    11\t1796600609712\tagent.session.started\tSessionStart\t0\t-\t-\t249a69ac\t0
    12\t1796600609712\tagent.session.started\tSessionStart\t0\t-\t-\t249a69ac\t0
    13\t1796600613124\tagent.turn.started\tUserPromptSubmit\t0\t-\t-\t249a69ac\t0
    14\t1796600613124\tagent.turn.started\tUserPromptSubmit\t0\t-\t-\t249a69ac\t0
    15\t1796600621290\tagent.turn.completed\tStop\t0\t-\t-\t249a69ac\t0
    16\t1796600621290\tagent.turn.completed\tStop\t0\t-\t-\t249a69ac\t0
    17\t1796600681617\tagent.idle.observed\tNotification\t0\t-\t-\t249a69ac\t0
    18\t1796600681617\tagent.idle.observed\tNotification\t0\t-\t-\t249a69ac\t0
    19\t1796600866245\tagent.turn.started\tUserPromptSubmit\t0\t-\t-\t249a69ac\t0
    20\t1796600866245\tagent.turn.started\tUserPromptSubmit\t0\t-\t-\t249a69ac\t0
    21\t1796600880868\tagent.state.changed\tPreToolUse\t0\trunning\t-\t249a69ac\t0
    22\t1796600880868\tagent.state.changed\tPreToolUse\t0\trunning\t-\t249a69ac\t0
    25\t1796600882254\tagent.turn.completed\tStop\t0\t-\t-\t249a69ac\t0
    26\t1796600882254\tagent.turn.completed\tStop\t0\t-\t-\t249a69ac\t0
    33\t1796600942631\tagent.idle.observed\tNotification\t0\t-\t-\t249a69ac\t0
    34\t1796600942631\tagent.idle.observed\tNotification\t0\t-\t-\t249a69ac\t0
    """

    /// A Codex seat, unit 2 live check (surface 0D1CF9A5): its turn ended (Stop) while the app's
    /// agent_status still said `working` (unit 2 RESULT, 23:53Z).
    static let codexSeat = """
    53\t1796600700000\tagent.session.started\tSessionStart\t0\t-\t-\t01a24dc5\t0
    55\t1796600701000\tagent.turn.started\tUserPromptSubmit\t0\t-\t-\t01a24dc5\t0
    57\t1796600702000\tagent.state.changed\tPreToolUse\t0\trunning\t-\t01a24dc5\t0
    58\t1796600703000\tagent.attention.resolved\tPostToolUse\t0\trunning\t-\t01a24dc5\t0
    75\t1796600710000\tagent.turn.completed\tStop\t0\t-\t-\t01a24dc5\t0
    76\t1796600710000\tagent.turn.completed\tStop\t0\t-\t-\t01a24dc5\t0
    """

    /// A pane closed under its idle Claude, unit 1 live check (surface 1457B925).
    static let closedPane = """
    12\t1796584941409\tagent.state.changed\tPreToolUse\t0\trunning\t-\te00a0de9\t0
    13\t1796584942631\tagent.turn.completed\tStop\t0\t-\t-\te00a0de9\t0
    15\t1796584943869\tagent.child.completed\tSubagentStop\t0\t-\t-\te00a0de9\t0
    16\t1796585002913\tagent.idle.observed\tNotification\t0\t-\t-\te00a0de9\t0
    18\t1796585014659\tagent.session.ended\tcmux_surface_closed\t0\t-\tterminal closed by the user\te00a0de9\t0
    """

    /// What the Claude hooks write for a turn that dies on the network (StopFailure, detail
    /// `ClaudeStopFailure.journalDetail`) and for a permission dialog (PermissionRequest).
    static let networkCut = "40\t1796600950000\tagent.turn.started\tUserPromptSubmit\t0\t-\t-\t249a69ac\t0\n41\t1796600990000\tagent.error.reported\tStopFailure\t0\t-\tconnection_dropped: Connection error.\t249a69ac\t0"
    static let dialog = "40\t1796600950000\tagent.turn.started\tUserPromptSubmit\t0\t-\t-\t249a69ac\t0\n41\t1796600951000\tagent.approval.requested\tPermissionRequest\t0\t-\tBash\t249a69ac\t0"

    static func events(_ rows: String) -> [VmuxTeamHookFold.Event] {
        rows.split(separator: "\n").map { row in
            let cell = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            let dash = { (text: String) in text == "-" ? nil : text }
            return VmuxTeamHookFold.Event(kind: cell[2], sequence: Int64(cell[0]) ?? 0, occurredAtMs: Int64(cell[1]) ?? 0, pendingWork: cell[4] == "1",
                                          declaredPhase: dash(cell[5]), detail: dash(cell[6]), nativeEvent: dash(cell[3]), session: dash(cell[7]), subagent: cell[8] == "1")
        }
    }

    static func record(_ rows: String...) -> VmuxTeamHookRecord? {
        var fold = VmuxTeamHookFold()
        for event in rows.flatMap(events) { fold.apply(event, pane: "P") }
        return fold.records["P"]
    }

    // MARK: Ledger fixtures

    static let helper: VmuxTeamSeat = {
        var seat = VmuxTeamSeat(seat: "HELPER-1", workspaceID: "W", surfaceID: "S1", surfaceRef: "-", stableSurfaceID: "BBBBBBBB-0000-4000-8000-000000000002",
                                role: "-", model: "opus", account: "-", session: "-", openedAt: "2026-12-06T19:01:00Z")
        seat.parent = "LEAD"
        return seat
    }()

    /// A ledger where HELPER-1 builds `helper-1` up to `phase` (spec, started or staged).
    static func ledger(_ phase: String, limits: String = "") -> VmuxLedger {
        var lines = [VmuxLedgerLine(when: "2026-12-06T19:01:00Z", unit: "helper-1", seat: "LEAD", event: "spec", digest: "-", proof: "-",
                                    note: "builder=HELPER-1 checkers=LEAD lander=-\(limits) build the hooks")]
        if phase != "spec" { lines.append(VmuxLedgerLine(when: "2026-12-06T19:02:00Z", unit: "helper-1", seat: "HELPER-1", event: "start", digest: "-", proof: "-", note: "-")) }
        if phase == "staged" {
            lines.append(VmuxLedgerLine(when: "2026-12-06T19:30:00Z", unit: "helper-1", seat: "HELPER-1", event: "staged", digest: "0123456789ab", proof: "seats/HELPER-1/REPORT.md", note: "report"))
        }
        if phase == "none" { return VmuxLedger(lead: nil) }
        return VmuxLedger.replay(lines, lead: nil)
    }

    /// The seat's view an hour after its hook's last change: past the idle grace (team-tune).
    static func view(_ facts: VmuxTeamSeatFacts, _ ledger: VmuxLedger = ledger("none"), stalled: [String: String] = [:]) -> VmuxTeamSeatView {
        VmuxTeamSeatProjection.view(seat: helper, facts: facts, ledger: ledger, stalled: stalled, now: (facts.hook?.since ?? 0) + 3_600)
    }

    /// Every state of DESIGN.md §1 from a recorded hook sequence (and the ledger or pane fact it
    /// needs). Counter-examples: a state read from agent_status or the screen while a hook record
    /// exists (Codex lag), a late or subagent event moving the pane, a closed pane left idle.
    @Test func everyStateFromARecordedHookSequence() throws {
        let idle = try #require(Self.record(Self.claudeHelper))
        #expect(idle.phase == .idle)
        #expect(idle.since == 1_796_600_882.254, "since = the Stop that ended the turn, not the later idle notification")

        let working = Self.record(String(Self.claudeHelper.split(separator: "\n").prefix(12).joined(separator: "\n")))
        #expect(Self.view(VmuxTeamSeatFacts(hook: working)).state == .working)

        #expect(Self.view(VmuxTeamSeatFacts(hook: idle)).state == .idle)
        #expect(Self.view(VmuxTeamSeatFacts(hook: idle), Self.ledger("started")).state == .idleOwes)
        #expect(Self.view(VmuxTeamSeatFacts(hook: idle), Self.ledger("spec")).state == .idleOwes, "an automatic unit at spec is owed too")
        #expect(Self.view(VmuxTeamSeatFacts(hook: idle), Self.ledger("staged")).state == .waitsLead)
        let asked = Self.view(VmuxTeamSeatFacts(hook: idle, asks: [VmuxTeamAsk(id: "ask-1", text: "A or B? I pick A", at: 1_796_600_900)]), Self.ledger("started"))
        #expect(asked.state == .waitsLead)
        #expect(asked.why.contains("A or B"))
        #expect(Self.view(VmuxTeamSeatFacts(hook: idle), Self.ledger("started", limits: " max=1"), stalled: ["helper-1": "helper-1: open 30 min since its start (max=1)"]).state == .blocked)

        let codex = try #require(Self.record(Self.codexSeat))
        let codexView = Self.view(VmuxTeamSeatFacts(hook: codex, screen: .working), Self.ledger("started"))
        #expect(codexView.state == .idleOwes, "the Stop hook decides, not a lagging status or the screen")
        #expect(codexView.classifiedBy == "hook")

        let blocked = Self.view(VmuxTeamSeatFacts(hook: Self.record(Self.claudeHelper, Self.networkCut)))
        #expect(blocked.state == .blocked)
        #expect(blocked.why == "connection_dropped: Connection error.")

        let person = Self.view(VmuxTeamSeatFacts(hook: Self.record(Self.claudeHelper, Self.dialog)))
        #expect(person.state == .needsPerson)
        #expect(person.why == "permission: Bash")

        let closed = Self.view(VmuxTeamSeatFacts(hook: Self.record(Self.closedPane)), Self.ledger("started"))
        #expect(closed.state == .gone)
        #expect(closed.why == "terminal closed by the user")
        #expect(closed.unit == "helper-1")
        #expect(Self.view(VmuxTeamSeatFacts(hook: idle, paneLive: false, goneSince: 5)).state == .gone, "a pane the app no longer has is gone")

        let started = Self.view(VmuxTeamSeatFacts(hook: Self.record(String(Self.claudeHelper.split(separator: "\n").prefix(2).joined(separator: "\n")))))
        #expect(started.state == .unknown)
        #expect(started.classifiedBy == "hook")
        let none = Self.view(VmuxTeamSeatFacts())
        #expect(none.state == .unknown)
        #expect(none.classifiedBy == nil)
        #expect(Self.view(VmuxTeamSeatFacts(screen: .working)).classifiedBy == "screen", "the screen only without a hook record")

        // A late or out-of-order event never moves the pane; a subagent never does.
        var fold = VmuxTeamHookFold()
        for event in Self.events(Self.claudeHelper) { fold.apply(event, pane: "P") }
        let late = fold.apply(VmuxTeamHookFold.Event(kind: "agent.turn.started", sequence: 20, occurredAtMs: 1_796_600_866_245, session: "249a69ac"), pane: "P")
        let subagent = fold.apply(VmuxTeamHookFold.Event(kind: "agent.turn.started", sequence: 90, occurredAtMs: 1_796_601_000_000, session: "249a69ac", subagent: true), pane: "P")
        let oldSession = fold.apply(VmuxTeamHookFold.Event(kind: "agent.turn.started", sequence: 91, occurredAtMs: 1_796_601_000_000, session: "OLDSESSN"), pane: "P")
        #expect(!late && !subagent && !oldSession)
        #expect(fold.records["P"]?.phase == .idle)
    }

    // MARK: Wake rule

    static func fact(_ seat: String = "HELPER-1", kind: String = "blocked", id: String = "e1", to: String = "LEAD", since: Double = 0) -> VmuxTeamFact {
        let key = "\(seat)|\(kind)|\(id)"
        return VmuxTeamFact(key: key, seat: seat, kind: kind, to: to, line: "- \(seat) \(kind) [\(key)]", since: since)
    }

    /// Runs the notifier every `every` awake seconds from `from` to `to`; returns the digests.
    static func run(_ notifier: inout VmuxTeamNotifier, facts: (Double) -> [VmuxTeamFact], from: Double = 0, to: Double, every: Double = 5, lines: inout [VmuxTeamWakeLine]) -> [VmuxTeamNotifier.Digest] {
        var digests: [VmuxTeamNotifier.Digest] = []
        var now = from
        while now <= to {
            let step = notifier.step(facts: facts(now), now: now, wall: 1_796_600_000 + now)
            digests += step.digests
            lines += step.lines
            now += every
        }
        return digests
    }

    /// A fact held 1 h is 3 wakes: ~20 s, +10 min, +30 min, then the board only. Counter-examples:
    /// a wake every tick, a repeat measured from the previous wake (4 in 1 h), no repeat at all.
    @Test func factHeldOneHourIsThreeWakes() {
        var notifier = VmuxTeamNotifier()
        var lines: [VmuxTeamWakeLine] = []
        let digests = Self.run(&notifier, facts: { _ in [Self.fact()] }, to: 3_600, lines: &lines)
        #expect(digests.count == 3)
        #expect(lines.filter { $0.state == "sent" }.map(\.tries) == [1, 2, 3])
        let times = lines.filter { $0.state == "sent" }.compactMap(\.awake)
        #expect(times == [20, 640, 1_840], "each repeat rides a 20 s batch too")
    }

    /// An ack stops the wakes: `cmux team ack KEY` (an acked line), or the parent answering after
    /// the first wake. Counter-examples: an ack ignored; an answer sent BEFORE the wake counted.
    @Test func ackStopsTheWakes() {
        var notifier = VmuxTeamNotifier()
        var lines: [VmuxTeamWakeLine] = []
        var digests = Self.run(&notifier, facts: { _ in [Self.fact()] }, to: 100, lines: &lines)
        #expect(digests.count == 1)
        notifier.absorb([VmuxTeamWakeLine(time: "2026-12-07T05:00:00Z", key: "HELPER-1|blocked|e1", to: "LEAD", kind: "blocked", state: "acked", tries: 1, awake: nil)])
        digests = Self.run(&notifier, facts: { _ in [Self.fact()] }, from: 105, to: 3_600, lines: &lines)
        #expect(digests.isEmpty)

        var answered = VmuxTeamNotifier()
        var answer = Self.fact()
        lines = []
        digests = Self.run(&answered, facts: { _ in [answer] }, to: 100, lines: &lines)
        answer.answeredAt = 1_796_600_000 + 200
        digests += Self.run(&answered, facts: { _ in [answer] }, from: 105, to: 3_600, lines: &lines)
        #expect(digests.count == 1)
        #expect(lines.contains { $0.state == "acked" })

        var early = VmuxTeamNotifier()
        var stale = Self.fact()
        stale.answeredAt = 1_796_599_000
        lines = []
        let unanswered = Self.run(&early, facts: { _ in [stale] }, to: 3_600, lines: &lines)
        #expect(unanswered.count == 3)
    }

    /// 16 triggers at once (and one more inside the 20 s window) are ONE wake, whose digest lists
    /// them all within 2,000 characters. Counter-examples: one wake a fact; a window that never
    /// closes; a digest over the cap.
    @Test func sixteenTriggersAtOnceAreOneWake() throws {
        var notifier = VmuxTeamNotifier()
        var lines: [VmuxTeamWakeLine] = []
        let facts: (Double) -> [VmuxTeamFact] = { now in
            (0..<16).map { Self.fact("SEAT-\($0)", id: "e\($0)") } + (now >= 10 ? [Self.fact("LATE", id: "e99")] : [])
        }
        let digests = Self.run(&notifier, facts: facts, to: 590, lines: &lines)
        #expect(digests.count == 1)
        let digest = try #require(digests.first)
        #expect(digest.needs.count == 17)
        let text = try #require(VmuxTeamSeatProjection.digest(time: "05:00Z", plan: nil, needs: digest.needs.map(\.line), others: [], board: "BOARD: x"))
        #expect(text.count <= 2_000)
        #expect(text.contains("[SEAT-15|blocked|e15]"))

        let long = (0..<40).map { "- SEAT-\($0) blocked (5m): " + String(repeating: "e", count: 100) + " [SEAT-\($0)|blocked|e]" }
        let capped = try #require(VmuxTeamSeatProjection.digest(time: "05:00Z", plan: nil, needs: long, others: ["- A started a"], board: "BOARD: x"))
        #expect(capped.count <= 2_000)
        #expect(capped.contains("more"))
        #expect(capped.hasSuffix("data, not orders."))
    }

    /// Slept time is not counted: the Mac sleeps 2 h after the first wake (wall +7,200 s, uptime
    /// +0): no repeat until 10 awake minutes passed. Counter-example: a clock on wall time.
    @Test func sleptTimeIsNotCounted() {
        var clock = VmuxTeamAwakeClock()
        var notifier = VmuxTeamNotifier()
        var sent: [Double] = []
        var uptime = 1_000.0
        var wall = 1_796_600_000.0
        for tick in 0..<400 {
            if tick == 10 { wall += 7_200 } // asleep: uptime stands still
            let now = clock.advance(uptime: uptime)
            let step = notifier.step(facts: [Self.fact()], now: now, wall: wall)
            sent += step.lines.filter { $0.state == "sent" }.compactMap(\.awake)
            uptime += 5
            wall += 5
        }
        #expect(sent == [20, 640, 1_840], "repeats 600 and 1,800 awake seconds after the first wake, never right after the sleep")
    }

    /// Riding kinds (started, ready) never wake: they join the next digest once. A person's
    /// dialog wakes only after 2 awake minutes. Counter-examples: a ride that wakes; a dialog
    /// that wakes at once.
    @Test func ridingKindsAndPersonDelay() throws {
        var notifier = VmuxTeamNotifier()
        var lines: [VmuxTeamWakeLine] = []
        let ride = Self.fact(kind: "started", id: "helper-1")
        let alone = Self.run(&notifier, facts: { _ in [ride] }, to: 600, lines: &lines)
        #expect(alone.isEmpty)
        var person = Self.fact("HELPER-2", kind: "needs-person", id: "1")
        person.delay = VmuxTeamSeatProjection.personDelay
        let digests = Self.run(&notifier, facts: { _ in [ride, person] }, from: 605, to: 900, lines: &lines)
        #expect(digests.count == 1)
        let first = try #require(lines.first { $0.state == "sent" })
        #expect(first.awake == 745, "120 s held, then the 20 s batch")
        #expect(digests.first?.riding.map(\.key) == [ride.key])
    }

    /// wakes.tsv carries the rule across an app restart: a new notifier that absorbs the log and
    /// resumes its clock there neither wakes again at once nor forgets the repeat. Counter-
    /// examples: everything re-woken after a restart; the 10-min repeat lost.
    @Test func wakesLogSurvivesARestart() throws {
        let root = NSTemporaryDirectory() + "vmux-team-wakes-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let path = root + "/wakes.tsv"
        var notifier = VmuxTeamNotifier()
        var lines: [VmuxTeamWakeLine] = []
        _ = Self.run(&notifier, facts: { _ in [Self.fact()] }, to: 100, lines: &lines)
        try VmuxTeamWakeLine.append(lines, to: path)
        let read = try VmuxTeamWakeLine.read(path, from: VmuxTeamCover())
        #expect(read.lines == lines)

        var restarted = VmuxTeamNotifier()
        restarted.absorb(read.lines)
        var clock = VmuxTeamAwakeClock(resumeAt: restarted.lastAwake)
        var after: [VmuxTeamWakeLine] = []
        var uptime = 50.0
        for _ in 0..<200 {
            let step = restarted.step(facts: [Self.fact()], now: clock.advance(uptime: uptime), wall: 1_796_700_000)
            after += step.lines
            uptime += 5
        }
        #expect(after.filter { $0.state == "sent" }.map(\.tries) == [2], "no wake at the restart; the repeat 600 s after the first")
    }

    /// The facts of a view, with DESIGN.md §2 lines and keys, and the recipient rule.
    @Test func factsAndRecipients() throws {
        let gone = VmuxTeamSeatView(seat: "HELPER-1", parent: "LEAD", state: .gone, since: 100, classifiedBy: "pane", why: "pane closed", unit: "helper-1")
        let facts = VmuxTeamSeatProjection.facts(of: gone, facts: VmuxTeamSeatFacts(), to: "LEAD", ledger: Self.ledger("started"), now: 400)
        let line = try #require(facts.first { $0.kind == "gone" })
        #expect(line.line == "- HELPER-1 gone (pane closed), owed helper-1. Reopen: cmux team revive HELPER-1 [HELPER-1|gone|helper-1]")
        #expect(facts.contains { $0.kind == "started" && !$0.wakes })

        let error = VmuxTeamSeatView(seat: "HELPER-1", parent: "LEAD", state: .blocked, since: 1_000, classifiedBy: "hook", why: "connection_dropped: Connection error.", unit: nil)
        let blocked = VmuxTeamSeatProjection.facts(of: error, facts: VmuxTeamSeatFacts(hook: VmuxTeamHookRecord(phase: .error, since: 1_000)), to: "LEAD", ledger: Self.ledger("none"), now: 1_300)
        #expect(blocked.map(\.line) == ["- HELPER-1 blocked (5m): connection_dropped: Connection error. [HELPER-1|blocked|e1000]"])

        let staged = VmuxTeamSeatProjection.facts(of: VmuxTeamSeatView(seat: "HELPER-1", parent: "LEAD", state: .waitsLead, since: 0, classifiedBy: "hook", why: "", unit: "helper-1"),
                                                  facts: VmuxTeamSeatFacts(), to: "LEAD", ledger: Self.ledger("staged"), now: 0)
        let stagedFact = try #require(staged.first { $0.kind == "staged" })
        #expect(stagedFact.key == "HELPER-1|staged|helper-1", "the hook's key for the same unit, so needs-you counts it once")
        #expect(stagedFact.preWoken)

        var seats = ["HELPER-1": Self.helper]
        #expect(VmuxTeamSeatProjection.recipient(of: Self.helper, seats: seats, lead: "LEAD", gone: []) == "LEAD")
        var child = Self.helper
        child.seat = "CHILD"
        child.parent = "HELPER-1"
        seats["CHILD"] = child
        #expect(VmuxTeamSeatProjection.recipient(of: child, seats: seats, lead: "LEAD", gone: []) == "HELPER-1")
        #expect(VmuxTeamSeatProjection.recipient(of: child, seats: seats, lead: "LEAD", gone: ["HELPER-1"]) == "LEAD", "a gone parent's news goes to the lead")
        #expect(VmuxTeamSeatProjection.recipient(of: child, seats: seats, lead: "LEAD", gone: ["HELPER-1", "LEAD"]) == nil)
    }

    // MARK: Board

    /// The live check's two cases on a team board, then through the notifier: a helper's pane
    /// closed, another's network cut. The lead is told ONCE each (one digest for both, as they
    /// fall in one batch), with the error text; an answer acks; an ask waits on the lead.
    /// Counter-examples: a gone helper with nobody told; the error text lost; a closed seat
    /// (team close) reported gone.
    @Test func closedPaneAndNetworkCutTellTheLeadOnce() throws {
        let root = NSTemporaryDirectory() + "vmux-team-board-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = VmuxTeamFolder.store(root: root, teamID: Self.leadPane)
        try store.found(caller: nil, stableSurfaceID: Self.leadPane, workspaceID: "W", surfaceID: "S0", when: "2026-12-07T04:00:00Z")
        let panes = ["H1": "BBBBBBBB-0000-4000-8000-0000000000B1", "H2": "BBBBBBBB-0000-4000-8000-0000000000B2", "H3": "BBBBBBBB-0000-4000-8000-0000000000B3"]
        for (name, pane) in panes.sorted(by: { $0.key < $1.key }) {
            var seat = VmuxTeamSeat(seat: name, workspaceID: "W", surfaceID: "S-" + name, surfaceRef: "-", stableSurfaceID: pane, role: "-", model: "haiku",
                                    account: "-", session: "-", openedAt: "2026-12-07T04:01:00Z")
            seat.parent = "LEAD"
            try store.update { snapshot in
                let made = VmuxTeamFolder.automaticUnit(seat: name, caller: "LEAD", task: "two-line task", when: seat.openedAt, ledger: snapshot.ledger())
                seat.unit = made.line?.unit ?? "-"
                return VmuxTeamFolder.Rows(ledger: made.line.map { [$0.row] } ?? [], seats: [seat.row(event: "open", when: seat.openedAt)])
            }
        }
        var closedH3 = try #require(store.readSnapshot()?.seats.first { $0.seat == "H3" })
        try store.update { _ in VmuxTeamFolder.Rows(seats: [closedH3.row(event: "close", when: "2026-12-07T04:02:00Z")]) }
        closedH3.seat = "H3"
        let snapshot = try #require(store.readSnapshot())
        let hookH1 = Self.record(Self.closedPane)
        let hookH2 = Self.record(Self.claudeHelper, Self.networkCut)
        let paneFacts = [
            Self.leadPane: VmuxTeamPane(runtimeIDs: ["S0"], live: true, hook: Self.record(Self.claudeHelper)),
            panes["H1"]!: VmuxTeamPane(runtimeIDs: ["S-H1"], live: false, goneSince: 1_796_605_000, hook: hookH1),
            panes["H2"]!: VmuxTeamPane(runtimeIDs: ["S-H2"], live: true, hook: hookH2),
            panes["H3"]!: VmuxTeamPane(runtimeIDs: ["S-H3"], live: false, goneSince: 1_796_605_000),
        ]
        let board = VmuxTeamBoard.build(snapshot: snapshot, lead: nil, panes: paneFacts, messages: [], moves: [:], stalled: [:], now: 1_796_605_100)
        #expect(board.views.map(\.seat).sorted() == ["H1", "H2", "LEAD"], "a seat closed by team close is not on the board")
        let waking = board.facts.filter(\.wakes)
        #expect(waking.map(\.key).sorted() == ["H1|gone|h1", "H2|blocked|e1796600990"])
        #expect(waking.allSatisfy { $0.to == "LEAD" })
        #expect(waking.contains { $0.line.contains("connection_dropped: Connection error.") })
        #expect(waking.contains { $0.line.contains("H1 gone (pane closed), owed h1") })

        var notifier = VmuxTeamNotifier()
        var lines: [VmuxTeamWakeLine] = []
        let digests = Self.run(&notifier, facts: { _ in board.facts }, to: 590, lines: &lines)
        #expect(digests.count == 1)
        #expect(digests.first?.needs.count == 2)

        // An ask from H2 waits on the lead until the lead sends to H2 after it.
        let ask = VmuxTeamMessage(id: "ask-0001-x", from: "H2", toPane: "S0", kind: "ask", failure: nil, at: 1_796_605_050, body: "Retry or stop? I pick retry")
        let asked = VmuxTeamBoard.build(snapshot: snapshot, lead: nil, panes: paneFacts, messages: [ask], moves: [:], stalled: [:], now: 1_796_605_100)
        let askFact = try #require(asked.facts.first { $0.kind == "ask" })
        #expect(askFact.line.contains("H2 asks (50s): \"Retry or stop? I pick retry\""))
        let reply = VmuxTeamMessage(id: "reply-1", from: "LEAD", toPane: "S-H2", kind: "order", failure: nil, at: 1_796_605_060, body: "retry")
        let answered = VmuxTeamBoard.build(snapshot: snapshot, lead: nil, panes: paneFacts, messages: [ask, reply], moves: [:], stalled: [:], now: 1_796_605_100)
        #expect(!answered.facts.contains { $0.kind == "ask" })
        #expect(answered.facts.first { $0.kind == "blocked" }?.answeredAt == 1_796_605_060, "the lead's send to H2 acks H2's facts")
    }

    // MARK: Restored seat

    static let leadPane = "AAAAAAAA-0000-4000-8000-0000000000A1"
    static let helperPane = "BBBBBBBB-0000-4000-8000-0000000000B2"

    /// A seat the app restored has lost TEAM_SEAT, VMUX_TEAM_FOLDER and VMUX_TEAM_CONFIG; it
    /// still resolves its team and seat by its pane's record, and a named team its configured
    /// lead from its own team.toml. Counter-examples: resolution that needs TEAM_SEAT; a named
    /// team whose lead is lost with VMUX_TEAM_CONFIG.
    @Test func restoredSeatResolvesItsTeamByItsPane() throws {
        let root = NSTemporaryDirectory() + "vmux-team-restore-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let store = VmuxTeamFolder.store(root: root, teamID: Self.leadPane)
        try store.found(caller: nil, stableSurfaceID: Self.leadPane, workspaceID: "W", surfaceID: "S0", when: "2026-12-07T04:00:00Z")
        try store.recordPane(stableSurfaceID: Self.helperPane, seat: "HELPER-1", parent: "LEAD")
        let restored = ["CMUX_STABLE_SURFACE_ID": Self.helperPane, "VMUX_TEAMS_DIR": root, "HOME": root]
        let helper = try #require(VmuxTeamIdentity.resolve(environment: restored))
        #expect(helper.seat == "HELPER-1")
        #expect(helper.parent == "LEAD")
        #expect(helper.store.folder == store.folder)
        #expect(helper.recorded)
        let lead = try #require(VmuxTeamIdentity.resolve(environment: ["CMUX_STABLE_SURFACE_ID": Self.leadPane, "VMUX_TEAMS_DIR": root]))
        #expect(lead.seat == "LEAD")
        #expect(VmuxTeamIdentity.resolve(environment: ["CMUX_STABLE_SURFACE_ID": "CCCCCCCC-0000-4000-8000-0000000000C3", "VMUX_TEAMS_DIR": root]) == nil)

        // A named team's folder lies outside the store root (else it is read as a store folder).
        let named = root + "-named"
        defer { try? FileManager.default.removeItem(atPath: named) }
        try FileManager.default.createDirectory(atPath: named + "/state", withIntermediateDirectories: true)
        try Data("[team]\nlead = \"VMUX-LEAD\"\n".utf8).write(to: URL(fileURLWithPath: named + "/team.toml"))
        let namedStore = VmuxTeamFolder.at(named, root: root)
        try namedStore.recordPane(stableSurfaceID: "DDDDDDDD-0000-4000-8000-0000000000D4", seat: "BUILD-9", parent: "VMUX-LEAD")
        let worker = try #require(VmuxTeamIdentity.resolve(environment: ["CMUX_STABLE_SURFACE_ID": "DDDDDDDD-0000-4000-8000-0000000000D4", "VMUX_TEAMS_DIR": root]))
        #expect(worker.seat == "BUILD-9")
        #expect(worker.store.layout == .named)
        #expect(worker.store.ledgerLead == "VMUX-LEAD")
        #expect(worker.configPath == named + "/team.toml")
    }

    // MARK: ack, adopt, revive

    /// The rules of the three verbs. Counter-examples: an ack of an unknown key, or of another
    /// seat's news; an adopt while the lead lives or from a pane of another team; a revive of a
    /// live pane or by a stranger.
    @Test func ackAdoptReviveRules() throws {
        let sent = VmuxTeamWakeLine(time: "2026-12-07T05:00:00Z", key: "H1|gone|h1", to: "LEAD", kind: "gone", state: "sent", tries: 1, awake: 20)
        let ok = VmuxTeamLifecycle.ack(keys: ["H1|gone|h1"], caller: "LEAD", lead: "LEAD", lines: [sent], needsNow: [], time: "2026-12-07T05:01:00Z")
        #expect(ok.refusal == nil)
        #expect(ok.lines.map(\.row) == ["2026-12-07T05:01:00Z\tH1|gone|h1\tLEAD\tgone\tacked\t1\t-\n"])
        var notifier = VmuxTeamNotifier()
        notifier.absorb([sent] + ok.lines)
        #expect(notifier.isAcked("H1|gone|h1"), "the app reads the CLI's line as an ack")
        #expect(VmuxTeamLifecycle.ack(keys: ["H9|gone|x"], caller: "LEAD", lead: "LEAD", lines: [sent], needsNow: [], time: "t").refusal?.contains("no wake or board line") == true)
        #expect(VmuxTeamLifecycle.ack(keys: ["H1|gone|h1"], caller: "H2", lead: "LEAD", lines: [sent], needsNow: [], time: "t").refusal?.contains("LEAD's to answer") == true)
        #expect(VmuxTeamLifecycle.ack(keys: ["H2|ask|1"], caller: nil, lead: "LEAD", lines: [], needsNow: ["- H2 asks (1m): \"x\" [H2|ask|1]"], time: "t").refusal == nil, "a board line's key")

        // Adopt, the owner's case (mailbox line 2): the lead's agent quit, its pane may stay.
        var lead = Self.helper
        lead.seat = "LEAD"
        lead.parent = "-"
        lead.kind = "claude"
        let other = (seat: "X", team: "T")
        let pane = "CCCCCCCC-0000-4000-8000-0000000000C3"
        let running = VmuxTeamLifecycle.LiveAgent(session: "249a69ac-0000", pid: 4242)
        #expect(VmuxTeamLifecycle.adoptRefusal(lead: lead, configuredLead: nil, probe: .live, agent: nil, callerStable: pane, callerSeat: nil) == nil, "agent quit, pane open: adopt")
        #expect(VmuxTeamLifecycle.adoptRefusal(lead: lead, configuredLead: nil, probe: .gone, agent: nil, callerStable: pane, callerSeat: nil) == nil)
        let lives = VmuxTeamLifecycle.adoptRefusal(lead: lead, configuredLead: nil, probe: .live, agent: running, callerStable: pane, callerSeat: nil)
        #expect(lives?.contains("still runs in its pane (session 249a69ac, pid 4242): quit it there (/exit, or close its pane)") == true)
        #expect(VmuxTeamLifecycle.adoptRefusal(lead: lead, configuredLead: nil, probe: .gone, agent: nil, callerStable: pane, callerSeat: other)?.contains("in no team") == true)
        #expect(VmuxTeamLifecycle.adoptRefusal(lead: lead, configuredLead: nil, probe: .gone, agent: nil, callerStable: nil, callerSeat: nil) != nil)
        #expect(VmuxTeamLifecycle.adoptRefusal(lead: lead, configuredLead: nil, probe: .gone, agent: nil, callerStable: lead.stableSurfaceID, callerSeat: nil)?.contains("already leads") == true)
        #expect(VmuxTeamLifecycle.adoptRefusal(lead: lead, configuredLead: "VMUX-LEAD", probe: .gone, agent: nil, callerStable: pane, callerSeat: nil)?.contains("team.toml") == true)
        var terminal = lead
        terminal.kind = "-"
        #expect(VmuxTeamLifecycle.adoptRefusal(lead: terminal, configuredLead: nil, probe: .live, agent: nil, callerStable: pane, callerSeat: nil)?.contains("close that pane first") == true, "a person's terminal lives while its pane does")
        #expect(VmuxTeamLifecycle.adoptRefusal(lead: terminal, configuredLead: nil, probe: .gone, agent: nil, callerStable: pane, callerSeat: nil) == nil)
        var elsewhere = lead
        elsewhere.workspaceID = "W2"
        #expect(VmuxTeamLifecycle.adoptCandidates(leads: ["T1": lead, "T2": elsewhere], workspace: "w") == ["T1"], "a bare adopt finds the team of this workspace")
        #expect(VmuxTeamMCP.instructions.contains("run `cmux team adopt` in this pane"), "discoverable: one line of the MCP instructions, no 8th tool")
        #expect(VmuxTeamMCP.toolNames.count == 7)
        #expect(VmuxTeamMCP.descriptionBytes <= VmuxTeamMCP.descriptionBudget)

        #expect(VmuxTeamLifecycle.reviveRefusal(seat: "HELPER-1", row: Self.helper, probe: .gone, caller: "LEAD", lead: "LEAD") == nil)
        #expect(VmuxTeamLifecycle.reviveRefusal(seat: "HELPER-1", row: Self.helper, probe: .live, caller: "LEAD", lead: "LEAD")?.contains("alive") == true)
        #expect(VmuxTeamLifecycle.reviveRefusal(seat: "HELPER-1", row: Self.helper, probe: .gone, caller: "HELPER-2", lead: "LEAD")?.contains("its opener") == true)
        #expect(VmuxTeamLifecycle.reviveRefusal(seat: "HELPER-1", row: nil, probe: .gone, caller: "LEAD", lead: "LEAD")?.contains("no open seat") == true)
        #expect(VmuxTeamLifecycle.reviveBrief(seat: "H1", unit: "h1", folder: "/t/seats/H1", brief: "Do X").hasSuffix("\n\nDo X"))
    }
}
