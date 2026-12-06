import CMUXAgentLaunch
import Foundation
import Testing

/// Step 5: park and wake on a fake clock, and invariant B under lying probes.
@Suite("ClaudeAccountParkWake")
struct ClaudeAccountParkWakeTests {
    static let start: Double = 1_794_496_800
    /// How long each failing account stays out in these runs (the server's reset), seconds.
    static let outFor: Double = 5 * 3_600

    /// One session whose every launch fails at once with a real limit, while every probe says
    /// "plenty left". Runs until `end`; returns each move's (time, target) and the parks.
    static func lyingRun(slots: Int, includeDefault: Bool, until end: Double) throws -> (moves: [(Double, String)], parks: Int, accounts: TempAccounts) {
        let accounts = try TempAccounts(slots: slots, includeDefault: includeDefault)
        let clock = FakeClock(start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let pool = accounts.store.pool()
        var current = pool[0]
        var moves: [(Double, String)] = []
        var parks = 0
        var failures = 0
        // Bounded loop: a solution without invariant B would move forever.
        while clock.now < end, failures < 500 {
            failures += 1
            let record = "rec-\(failures)"
            let path = try accounts.transcript(recordID: record, resetsAt: clock.now + outFor, at: clock.now)
            let parking = ClaudeParkedSession(session: "S", from: current.id, workspaceID: "w", surfaceID: "p", command: "claude --resume S", at: clock.now)
            switch service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: current), parking: parking) {
            case let .move(recordID, to):
                service.finishMove(recordID: recordID, error: nil)
                moves.append((clock.now, to.id))
                current = to
                clock.set(clock.now + 30)
            case .parked:
                parks += 1
                // Asleep until the wake time; the wake probe lies too.
                var woken: [(session: ClaudeParkedSession, target: ClaudeAccount)]?
                while woken == nil, clock.now < end {
                    let wakeAt = accounts.store.peekState().wakeAt ?? (clock.now + 600)
                    guard wakeAt < end else { clock.set(end); break }
                    clock.set(max(wakeAt, clock.now + 1))
                    woken = service.wakeIfDue()
                }
                guard let target = woken?.first?.target else { break }
                #expect(woken?.map(\.session.session) == ["S"])
                moves.append((clock.now, target.id))
                current = target
            case let other:
                Issue.record("unexpected outcome \(other)")
                return (moves, parks, accounts)
            }
        }
        return (moves, parks, accounts)
    }

    @Test("B: lying probes, every launch fails: exactly pool-1 moves, then one park", arguments: [(3, false, 2), (3, true, 3)])
    func boundedMoves(slots: Int, includeDefault: Bool, expectedMoves: Int) throws {
        let run = try Self.lyingRun(slots: slots, includeDefault: includeDefault, until: Self.start + 600)
        #expect(run.moves.count == expectedMoves)
        #expect(run.parks == 1)
        // Never onto an account that is out: each target is distinct within the window.
        #expect(Set(run.moves.map(\.1)).count == run.moves.count)
        #expect(run.accounts.log.contains { $0.contains(" park ") })
        #expect(run.accounts.log.contains { $0.contains(" all-out ") })
    }

    @Test("B over 24 h: at most one move onto an account per recheck interval")
    func oneMovePerReset() throws {
        let run = try Self.lyingRun(slots: 3, includeDefault: true, until: Self.start + 86_400)
        var lastMoveOnto: [String: Double] = [:]
        for (time, target) in run.moves {
            if let previous = lastMoveOnto[target] {
                #expect(time - previous >= ClaudeAccountEngine().recheckOutEvery, "moved onto \(target) twice inside one recheck interval")
            }
            lastMoveOnto[target] = time
        }
        // 4 accounts, each usable again at most once per 30-minute recheck: never runaway.
        #expect(run.moves.count <= 4 * (Int(86_400 / ClaudeAccountEngine().recheckOutEvery) + 1))
        #expect(run.moves.count >= 4)
        #expect(run.parks >= 4)
    }

    @Test("Park, then wake at the earliest reset plus one minute onto the account that reset")
    func parkAndWake() throws {
        let accounts = try TempAccounts(slots: 2, includeDefault: false)
        let clock = FakeClock(Self.start)
        // Slot 2 is out until 17:00 (capture), slot 1 fails now with a reset on 15 Nov.
        let prober = TableProber(answers: ["2": ClaudeAccountProbe.classify([ClaudeAccountFixtures.probeSlot2])])
        let service = accounts.service(prober: prober, clock: clock)
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        let path = try accounts.transcript(recordID: "r-park", resetsAt: ClaudeAccountFixtures.resetSlot1)
        let parking = ClaudeParkedSession(session: "S", from: "1", workspaceID: "w", surfaceID: "p", command: "claude --resume S", at: clock.now)
        guard case let .parked(_, wakeAt, slot) = service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: parking) else {
            Issue.record("expected a park")
            return
        }
        #expect(slot == "2")
        #expect(wakeAt == ClaudeAccountFixtures.resetSlot2 + 60)
        // Before the wake time nothing happens and nothing is probed.
        clock.set(ClaudeAccountFixtures.resetSlot2 + 59)
        #expect(service.wakeIfDue() == nil)
        // At the wake time slot 2 is probed: now it answers allowed, so S goes there.
        let fresh = TableProber(answers: ["2": ClaudeAccountProbe.classify([ClaudeAccountFixtures.probeSlot3])])
        var awake = accounts.service(prober: fresh, clock: clock)
        awake.engine = service.engine
        clock.set(ClaudeAccountFixtures.resetSlot2 + 60)
        let woken = try #require(awake.wakeIfDue())
        #expect(woken.map(\.target.id) == ["2"])
        #expect(woken.map(\.session.command) == ["claude --resume S"])
        #expect(accounts.store.peekState().parked.isEmpty)
        #expect(accounts.log.contains { $0.contains(" wake result=usable slot=2 sessions=1") })
    }

    @Test("A wake that finds the account still out re-arms, never sooner than 10 minutes")
    func rearm() throws {
        let accounts = try TempAccounts(slots: 1, includeDefault: false)
        let clock = FakeClock(Self.start)
        // At the wake the probe says "out for 2 more minutes": the next look still waits 10.
        let soon = Self.start + 3_660 + 120
        let rejecting = TableProber(answers: ["1": .reading(ClaudeUsageReading(rejected: true, resetsAt: soon, limitType: "seven_day", windows: []))])
        let service = accounts.service(prober: rejecting, clock: clock)
        let slot1 = try #require(accounts.store.pool().first)
        let path = try accounts.transcript(recordID: "r-rearm", resetsAt: Self.start + 3_600)
        let parking = ClaudeParkedSession(session: "S", from: "1", workspaceID: nil, surfaceID: nil, command: nil, at: clock.now)
        _ = service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: parking)
        clock.set(Self.start + 3_660)
        #expect(service.wakeIfDue() == nil)
        // Round 1: the probe's 2-minute reset is raised to the 10-minute out floor, plus the
        // 1-minute wake delay.
        let next = try #require(accounts.store.peekState().wakeAt)
        #expect(next == clock.now + 600 + 60)
    }

    @Test("B: a reading saying plenty is left ends an out mark only once the mark is 30 minutes old")
    func readingClearsOnlyAnOldMark() {
        let engine = ClaudeAccountEngine()
        let slot = ClaudeAccount(id: "1", directory: "/s/1")
        var marked = ClaudeAccountSlotState(outUntil: Self.start + Self.outFor)
        marked.outSince = Self.start
        var state = ClaudeAccountState(slots: ["1": marked])
        let plenty = ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [ClaudeUsageWindow(kind: "seven_day", utilization: 0, resetsAt: Self.start + 86_400)])
        // A young mark stays, whatever the probe claims, and the account is not probed again yet.
        _ = engine.apply(.reading(plenty), to: slot, state: &state, now: Self.start + 60)
        #expect(state.slots["1"]?.outUntil == Self.start + Self.outFor)
        #expect(engine.picker.pick(from: [slot], state: state, now: Self.start + 60) == nil)
        #expect(engine.staleAccounts(in: [slot], state: state, now: Self.start + 1_799).isEmpty)
        // 14 Nov 2026: the server reset the limit before the time it announced. After 30
        // minutes the account is read again, and an allowed reading makes it usable.
        #expect(engine.staleAccounts(in: [slot], state: state, now: Self.start + 1_860) == [slot])
        let events = engine.apply(.reading(plenty), to: slot, state: &state, now: Self.start + 1_860)
        #expect(state.slots["1"]?.outUntil == nil)
        #expect(events.contains { $0.kind == "out-cleared" })
        #expect(engine.picker.pick(from: [slot], state: state, now: Self.start + 1_860) == slot)
    }

    @Test("A rejected reading at the recheck keeps the mark; a full window with room elsewhere is read again too")
    func recheckKeepsARealLimit() {
        let engine = ClaudeAccountEngine()
        let slot = ClaudeAccount(id: "1", directory: "/s/1")
        var marked = ClaudeAccountSlotState(outUntil: Self.start + Self.outFor)
        marked.outSince = Self.start
        var state = ClaudeAccountState(slots: ["1": marked])
        let rejected = ClaudeUsageReading(rejected: true, resetsAt: Self.start + Self.outFor, limitType: "seven_day", windows: [])
        _ = engine.apply(.reading(rejected), to: slot, state: &state, now: Self.start + 1_860)
        #expect(state.slots["1"]?.outUntil == Self.start + Self.outFor)
        // An account at 96 % with no out mark is not usable; it is read again every 30 minutes.
        let full = ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [ClaudeUsageWindow(kind: "seven_day", utilization: 0.96, resetsAt: Self.start + 86_400)])
        var other = ClaudeAccountState()
        _ = engine.apply(.reading(full), to: slot, state: &other, now: Self.start)
        #expect(engine.staleAccounts(in: [slot], state: other, now: Self.start + 900).isEmpty)
        #expect(engine.staleAccounts(in: [slot], state: other, now: Self.start + 1_800) == [slot])
    }

    @Test("An early reset wakes the parked sessions at once")
    func earlyResetWakes() throws {
        let accounts = try TempAccounts(slots: 1, includeDefault: false)
        let clock = FakeClock(Self.start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let slot1 = try #require(accounts.store.pool().first)
        let path = try accounts.transcript(recordID: "r-early", resetsAt: Self.start + 4 * 86_400, at: Self.start)
        let parking = ClaudeParkedSession(session: "S", from: "1", workspaceID: "w", surfaceID: "p", command: "c", at: clock.now)
        guard case .parked = service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: parking) else {
            Issue.record("expected a park"); return
        }
        clock.set(Self.start + 1_700)
        service.refreshStaleAccounts()
        #expect(service.wakeIfDue() == nil)
        // The watcher's refresh, 30 minutes after the mark: the probe says allowed.
        clock.set(Self.start + 1_801)
        service.refreshStaleAccounts()
        let woken = try #require(service.wakeIfDue())
        #expect(woken.map(\.session.session) == ["S"] && woken.map(\.target.id) == ["1"])
        // Same account as before: the session is not told it changed account.
        let resume = "claude --resume S '\(ClaudeAccountService.movedMessage)'"
        #expect(ClaudeAccountMoveCommand.resume(resume, from: "1", to: woken[0].target) == "claude --resume S '\(ClaudeAccountService.sameAccountMessage)'")
        #expect(ClaudeAccountMoveCommand.resume(resume, from: "2", to: woken[0].target) == resume)
    }

    @Test("B: a limit whose reset is already past never sends the session back to the same account")
    func pastResetStillMovesAway() throws {
        let accounts = try TempAccounts(slots: 2, includeDefault: false)
        let clock = FakeClock(Self.start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        // Slot 1 looks best from its last reading (week resets first), and server and Mac
        // clocks disagree: the limit's reset is a minute in the past.
        try accounts.store.withState { state in
            let window = ClaudeUsageWindow(kind: "seven_day", utilization: 0.2, resetsAt: Self.start + 3_600)
            state.slots["1"] = ClaudeAccountSlotState(reading: ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [window]), readAt: Self.start)
        }
        let path = try accounts.transcript(recordID: "r-past", resetsAt: Self.start - 60)
        let parking = ClaudeParkedSession(session: "S", from: "1", workspaceID: nil, surfaceID: nil, command: nil, at: clock.now)
        guard case let .move(_, target) = service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: parking) else {
            Issue.record("expected a move")
            return
        }
        #expect(target.id == "2")
    }
}
