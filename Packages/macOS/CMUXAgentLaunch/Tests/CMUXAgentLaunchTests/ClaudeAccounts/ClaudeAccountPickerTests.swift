import CMUXAgentLaunch
import Testing

/// Step 3: the picker on a known-answer table, and amendment C (placement estimate).
@Suite("ClaudeAccountPicker")
struct ClaudeAccountPickerTests {
    static let now: Double = 1_000_000
    static let hour: Double = 3_600
    static let day: Double = 86_400

    /// An account named `id` with a slot folder.
    static func account(_ id: String) -> ClaudeAccount { ClaudeAccount(id: id, directory: "/slots/\(id)") }

    /// A state where each account has one 7-day window `used` that resets `resetIn` from now.
    static func state(_ windows: [String: (used: Double, resetIn: Double)], extra: [String: ClaudeUsageWindow] = [:]) -> ClaudeAccountState {
        var state = ClaudeAccountState()
        for (id, window) in windows {
            var list = [ClaudeUsageWindow(kind: "seven_day", utilization: window.used, resetsAt: now + window.resetIn)]
            if let more = extra[id] { list.append(more) }
            state.slots[id] = ClaudeAccountSlotState(reading: ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: list), readAt: now)
        }
        return state
    }

    @Test("Among comfortable accounts the soonest 7-day reset wins, not the emptiest")
    func soonestResetWins() {
        let pool = ["A", "B"].map(Self.account)
        let state = Self.state(["A": (0.10, 5 * Self.day), "B": (0.60, 1 * Self.day)])
        #expect(ClaudeAccountPicker().pick(from: pool, state: state, now: Self.now)?.id == "B")
    }

    @Test("Below comfortable headroom everywhere: the largest headroom wins")
    func largestHeadroomFallback() {
        let pool = ["A", "B"].map(Self.account)
        let state = Self.state(["A": (0.90, 1 * Self.day), "B": (0.88, 5 * Self.day)])
        #expect(ClaudeAccountPicker().pick(from: pool, state: state, now: Self.now)?.id == "B")
    }

    @Test("A full 5-hour window blocks an account whose week is nearly empty")
    func fiveHourBlock() {
        let pool = ["A", "B"].map(Self.account)
        let block = ClaudeUsageWindow(kind: "five_hour", utilization: 0.97, resetsAt: Self.now + 2 * Self.hour)
        let state = Self.state(["A": (0.05, 1 * Self.day), "B": (0.70, 6 * Self.day)], extra: ["A": block])
        #expect(ClaudeAccountPicker().pick(from: pool, state: state, now: Self.now)?.id == "B")
        // Once that 5-hour window has reset it no longer blocks.
        #expect(ClaudeAccountPicker().pick(from: pool, state: state, now: Self.now + 3 * Self.hour)?.id == "A")
    }

    @Test("An account marked out is not used before its reset, then is again")
    func notBeforeReset() {
        let pool = ["A", "B"].map(Self.account)
        var state = Self.state(["A": (0.0, 1 * Self.day), "B": (0.5, 6 * Self.day)])
        state.slots["A"]?.outUntil = Self.now + Self.hour
        #expect(ClaudeAccountPicker().pick(from: pool, state: state, now: Self.now)?.id == "B")
        #expect(ClaudeAccountPicker().pick(from: pool, state: state, now: Self.now + Self.hour - 1)?.id == "B")
        #expect(ClaudeAccountPicker().pick(from: pool, state: state, now: Self.now + Self.hour)?.id == "A")
    }

    @Test("A dead login is skipped until its retry time")
    func needsLogin() {
        let pool = ["A", "B"].map(Self.account)
        var state = Self.state(["A": (0.0, 1 * Self.day), "B": (0.5, 6 * Self.day)])
        state.slots["A"]?.needsLoginSince = Self.now
        #expect(ClaudeAccountPicker().pick(from: pool, state: state, now: Self.now)?.id == "B")
        state.slots["B"]?.needsLoginSince = Self.now
        #expect(ClaudeAccountPicker().pick(from: pool, state: state, now: Self.now) == nil)
    }

    @Test("All out: no pick, and the wake time is the earliest reset plus one minute")
    func allOutWakes() {
        let pool = ["A", "B", "C"].map(Self.account)
        var state = ClaudeAccountState()
        for (id, until) in [("A", 9 * Self.hour), ("B", 2 * Self.hour), ("C", 5 * Self.hour)] {
            state.slots[id] = ClaudeAccountSlotState(outUntil: Self.now + until)
        }
        #expect(ClaudeAccountPicker().pick(from: pool, state: state, now: Self.now) == nil)
        let release = ClaudeAccountPicker().earliestRelease(from: pool, state: state, now: Self.now)
        #expect(release?.account.id == "B" && release?.at == Self.now + 2 * Self.hour)
        let failure = ClaudeTurnFailure.usageLimit(recordID: "r1", resetsAt: Self.now + 9 * Self.hour, limitType: "seven_day", at: Self.now)
        let parking = ClaudeParkedSession(session: "s", from: "A", workspaceID: nil, surfaceID: nil, command: nil, at: Self.now)
        let (decision, target, _) = ClaudeAccountEngine().decide(failure, session: "s", from: pool[0], pool: pool, parking: parking, state: &state, now: Self.now)
        #expect(decision.outcome == .parked && target == nil)
        #expect(state.wakeAt == Self.now + 2 * Self.hour + 60)
    }

    /// Four failures at once (amendment C): B at 30 % headroom resetting first, C at 80 %.
    static func fourPlacements(placementCost: Double) -> [String] {
        var picker = ClaudeAccountPicker()
        picker.placementCost = placementCost
        var engine = ClaudeAccountEngine()
        engine.picker = picker
        let pool = ["B", "C"].map(Self.account)
        var state = Self.state(["B": (0.70, 1 * Self.day), "C": (0.20, 5 * Self.day)])
        return (0..<4).compactMap { index in
            engine.placeLaunch(session: "s\(index)", pool: pool, state: &state, now: Self.now).0?.id
        }
    }

    @Test("Amendment C known answer: four failures at once go B, B, C, C")
    func placementEstimate() {
        #expect(Self.fourPlacements(placementCost: 0.10) == ["B", "B", "C", "C"])
    }

    @Test("Negative control: ignoring placements sends all four to B, which the check rejects")
    func ignoringPlacementsFails() {
        let wrong = Self.fourPlacements(placementCost: 0)
        #expect(wrong == ["B", "B", "B", "B"])
        #expect(wrong != ["B", "B", "C", "C"])
    }
}
