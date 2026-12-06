import CMUXAgentLaunch
import Foundation
import Testing

/// Moving ahead of a limit: when a resting session leaves its account, where it goes, and
/// invariant D (no ping-pong). Known-answer tables on a fixed clock.
@Suite("ClaudeAccountDrain")
struct ClaudeAccountDrainTests {
    static let now = ClaudeAccountPickerTests.now
    static let day = ClaudeAccountPickerTests.day
    static let pool = ["A", "B", "C"].map(ClaudeAccountPickerTests.account)
    static let a = pool[0]

    /// The drain target for session `s` on account A in `state`.
    static func target(_ state: ClaudeAccountState, at time: Double = now, model: String? = nil) -> String? {
        ClaudeAccountEngine().drainTarget(session: "s", from: a, pool: pool, state: state, now: time, model: model)?.id
    }

    @Test("An account with room keeps its sessions")
    func belowThresholdStays() {
        let state = ClaudeAccountPickerTests.state(["A": (0.50, 3 * Self.day), "B": (0.05, 5 * Self.day)])
        #expect(Self.target(state) == nil)
    }

    @Test("At 90 % used a resting session leaves for an account with room")
    func nearlyFullLeaves() {
        let state = ClaudeAccountPickerTests.state(["A": (0.90, 3 * Self.day), "B": (0.05, 5 * Self.day)])
        #expect(Self.target(state) == "B")
    }

    @Test("Among good targets the soonest 7-day reset wins")
    func soonestResetTarget() {
        let state = ClaudeAccountPickerTests.state(["A": (0.90, 3 * Self.day), "B": (0.05, 5 * Self.day), "C": (0.30, 1 * Self.day)])
        #expect(Self.target(state) == "C")
    }

    @Test("No target with less than 40 % left, or not clearly better: the session stays")
    func noWeakTarget() {
        // B has 30 % left: under the 40 % floor.
        #expect(Self.target(ClaudeAccountPickerTests.state(["A": (0.90, 3 * Self.day), "B": (0.70, 5 * Self.day)])) == nil)
        // Two accounts at 90 %: neither is a refuge for the other (no ping-pong).
        #expect(Self.target(ClaudeAccountPickerTests.state(["A": (0.90, 3 * Self.day), "B": (0.90, 5 * Self.day)])) == nil)
    }

    @Test("An account never read is not a target")
    func unknownAccountIsNoRefuge() {
        let state = ClaudeAccountPickerTests.state(["A": (0.90, 3 * Self.day)])
        #expect(Self.target(state) == nil)
    }

    @Test("An account that is out, or whose reading is old, does not drain")
    func outOrStaleSourceStays() {
        var out = ClaudeAccountPickerTests.state(["A": (0.90, 3 * Self.day), "B": (0.05, 5 * Self.day)])
        out.slots["A"]?.outUntil = Self.now + 3_600
        #expect(Self.target(out) == nil)
        var stale = ClaudeAccountPickerTests.state(["A": (0.90, 3 * Self.day), "B": (0.05, 5 * Self.day)])
        stale.slots["A"]?.readAt = Self.now - 1_000
        #expect(Self.target(stale) == nil)
    }

    @Test("A session is drained at most once per hour")
    func restBetweenDrains() {
        var state = ClaudeAccountPickerTests.state(["A": (0.90, 3 * Self.day), "B": (0.05, 5 * Self.day)])
        state.drains = ["s": Self.now - 600]
        #expect(Self.target(state) == nil)
        state.drains = ["s": Self.now - 3_700]
        #expect(Self.target(state) == "B")
        // Another session of the same account is not held back.
        #expect(ClaudeAccountEngine().drainTarget(session: "other", from: Self.a, pool: Self.pool, state: state, now: Self.now)?.id == "B")
    }

    @Test("A model-only limit on the target is avoided for that model")
    func modelLimitOnTarget() {
        var state = ClaudeAccountPickerTests.state(["A": (0.90, 3 * Self.day), "B": (0.05, 1 * Self.day), "C": (0.10, 5 * Self.day)])
        state.slots["B"]?.modelOutUntil = ["fable": Self.now + 3_600]
        #expect(Self.target(state, model: "fable") == "C")
        #expect(Self.target(state, model: "opus") == "B")
    }

    @Test("A fast burn drains below 85 %; a slow one does not")
    func burnRateLead() {
        // 40 % -> 78 % in 20 min is 114 %/h: full within the 20 min lead.
        var fast = ClaudeAccountPickerTests.state(["A": (0.78, 3 * Self.day), "B": (0.05, 5 * Self.day)])
        fast.slots["A"]?.history = [[Self.now - 1_200, 0.40], [Self.now, 0.78]]
        #expect(Self.target(fast) == "B")
        // 70 % -> 78 % in 20 min is 24 %/h: 86 % in 20 min, under the 95 % line.
        var slow = fast
        slow.slots["A"]?.history = [[Self.now - 1_200, 0.70], [Self.now, 0.78]]
        #expect(Self.target(slow) == nil)
    }

    @Test("The burn rate is per hour, ignores samples before a reset, and needs 9 minutes of span")
    func burnRateValues() {
        let engine = ClaudeAccountEngine()
        var slot = ClaudeAccountSlotState()
        slot.history = [[Self.now - 1_800, 0.10], [Self.now, 0.20]]
        #expect(abs((engine.burnRate(slot, now: Self.now) ?? -1) - 0.20) < 1e-9)
        // 90 % then a reset to 2 %: only the two samples after the drop count (6 %/h).
        slot.history = [[Self.now - 3_600, 0.90], [Self.now - 1_800, 0.02], [Self.now, 0.05]]
        #expect(abs((engine.burnRate(slot, now: Self.now) ?? -1) - 0.06) < 1e-9)
        slot.history = [[Self.now - 300, 0.10], [Self.now, 0.20]]
        #expect(engine.burnRate(slot, now: Self.now) == nil)
    }

    @Test("The forecast says when the account is full, or nothing when the reset comes first")
    func forecast() {
        let engine = ClaudeAccountEngine()
        var state = ClaudeAccountPickerTests.state(["A": (0.55, 3 * Self.day)])
        state.slots["A"]?.history = [[Self.now - 3_600, 0.35], [Self.now, 0.55]]
        // 20 %/h from 55 %: 95 % in 2 h.
        #expect(abs((engine.forecastFull(state.slots["A"]!, now: Self.now) ?? 0) - (Self.now + 7_200)) < 1)
        var soon = ClaudeAccountPickerTests.state(["A": (0.55, 3_600)])
        soon.slots["A"]?.history = [[Self.now - 3_600, 0.35], [Self.now, 0.55]]
        #expect(engine.forecastFull(soon.slots["A"]!, now: Self.now) == nil)
    }

    @Test("A stored reading adds one history sample, bounded")
    func readingFeedsHistory() {
        let engine = ClaudeAccountEngine()
        var state = ClaudeAccountState()
        for step in 0..<30 {
            let time = Self.now + Double(step) * 600
            let reading = ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [ClaudeUsageWindow(kind: "seven_day", utilization: Double(step) / 100, resetsAt: Self.now + Self.day)])
            _ = engine.apply(.reading(reading), to: Self.a, state: &state, now: time)
        }
        #expect(state.slots["A"]?.history?.count == engine.historyKept)
        #expect(state.slots["A"]?.history?.last == [Self.now + 29 * 600, 0.29])
    }

    @Test("The service records a drain once: log line, placement, and no second drain")
    func serviceDrainsOnce() throws {
        let temp = try TempAccounts(slots: 2, includeDefault: false)
        let clock = FakeClock(Self.now)
        let service = temp.service(prober: LyingProber(clock: clock), clock: clock)
        let pool = temp.store.pool()
        try temp.store.withState { state in
            state = ClaudeAccountPickerTests.state([pool[0].id: (0.90, 3 * Self.day), pool[1].id: (0.05, 5 * Self.day)])
        }
        let moved = service.drainIfDue(session: "s", environment: temp.environment(on: pool[0]), model: nil)
        #expect(moved?.from.id == pool[0].id)
        #expect(moved?.to.id == pool[1].id)
        #expect(temp.log.filter { $0.contains(" drain session=s from=1 to=2 used=90%") }.count == 1)
        #expect(temp.store.peekState().placements["s"] == pool[1].id)
        #expect(service.drainIfDue(session: "s", environment: temp.environment(on: pool[0]), model: nil) == nil)
        // An unknown account (no launch capture) is never drained.
        #expect(service.drainIfDue(session: "t", environment: nil, model: nil) == nil)
        // A failed drain may be tried again after 5 minutes, not before.
        service.drainFailed(session: "s", reason: "test")
        clock.set(Self.now + 200)
        #expect(service.drainIfDue(session: "s", environment: temp.environment(on: pool[0]), model: nil) == nil)
        clock.set(Self.now + 400)
        #expect(service.drainIfDue(session: "s", environment: temp.environment(on: pool[0]), model: nil)?.to.id == pool[1].id)
    }

    @Test("A turn is over only when turn_duration follows the last prompt or reply")
    func turnEnded() {
        let user = #"{"type":"user","isSidechain":false,"message":{"role":"user"}}"#
        let reply = #"{"type":"assistant","isSidechain":false,"message":{"model":"claude-opus-5-5"}}"#
        let end = #"{"type":"system","subtype":"turn_duration","durationMs":4713}"#
        let meta = #"{"type":"file-history-snapshot"}"#
        let side = #"{"type":"assistant","isSidechain":true,"message":{}}"#
        #expect(ClaudeUsageReader.turnEnded(transcriptLines: [user, reply, end, meta]))
        // A subagent's records after the end do not reopen the turn.
        #expect(ClaudeUsageReader.turnEnded(transcriptLines: [user, reply, end, side]))
        #expect(!ClaudeUsageReader.turnEnded(transcriptLines: [user, reply, end, user]))
        #expect(!ClaudeUsageReader.turnEnded(transcriptLines: [user, reply]))
        #expect(!ClaudeUsageReader.turnEnded(transcriptLines: []))
    }
}
