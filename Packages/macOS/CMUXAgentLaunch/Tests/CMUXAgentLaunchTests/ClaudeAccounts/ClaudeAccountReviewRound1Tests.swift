import CMUXAgentLaunch
import Darwin
import Foundation
import Testing

/// Review round 1 (Opus 5.5 and Fable 5.2 reviewers, 12 Nov 2026): their reproductions, kept
/// as regressions. Each test asserts the behaviour the plan wants; they failed on the
/// round-0 code (see BUILD-REPORT "Review round 1 fixes").
@Suite("ClaudeAccountReviewRound1")
struct ClaudeAccountReviewRound1Tests {
    static let start: Double = 1_794_496_800

    /// Counts probe calls and gives one fixed answer; optionally checks the state lock is free.
    final class CountingProber: ClaudeAccountProbing, @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var lockedDuringProbe = false
        let answer: ClaudeProbeResult
        let lockPath: String?

        init(_ answer: ClaudeProbeResult, lockPath: String? = nil) {
            self.answer = answer
            self.lockPath = lockPath
        }

        var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
        var sawLockHeld: Bool { lock.lock(); defer { lock.unlock() }; return lockedDuringProbe }

        func probe(_ account: ClaudeAccount) -> ClaudeProbeResult {
            var held = false
            if let lockPath {
                // Another process trying the state lock while this probe runs.
                let descriptor = open(lockPath, O_CREAT | O_RDWR, 0o600)
                if descriptor >= 0 {
                    held = flock(descriptor, LOCK_EX | LOCK_NB) != 0
                    if !held { flock(descriptor, LOCK_UN) }
                    close(descriptor)
                }
            }
            lock.lock()
            count += 1
            lockedDuringProbe = lockedDuringProbe || held
            lock.unlock()
            return answer
        }
    }

    /// One session failing on every account with `reset(now)`; returns the moves made.
    static func pingPong(reset: (Double) -> Double, rounds: Int) throws -> Int {
        let accounts = try TempAccounts(slots: 2, includeDefault: false)
        let clock = FakeClock(start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        var current = try #require(accounts.store.pool().first)
        var moves = 0
        for index in 0..<rounds {
            let path = try accounts.transcript(recordID: "pp-\(index)", resetsAt: reset(clock.now), at: clock.now)
            let parking = ClaudeParkedSession(session: "S", from: current.id, workspaceID: nil, surfaceID: nil, command: nil, at: clock.now)
            guard case let .move(recordID, to) = service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: current), parking: parking) else { break }
            service.finishMove(recordID: recordID, error: nil)
            moves += 1
            current = to
            clock.set(clock.now + 30)
        }
        return moves
    }

    // MARK: P1-1 / both reviewers: an out mark always lasts a minimum time

    @Test("P1 bound: a reset in the past, 0, or now gives at most pool-1 moves", arguments: [-60.0, 0.0, -1e12])
    func pastResetIsBounded(offset: Double) throws {
        // offset -1e12 makes the reset 0 (and below): the fields Fable reproduced with.
        let moves = try Self.pingPong(reset: { max(0, $0 + offset) }, rounds: 50)
        #expect(moves <= 1, "invariant B broken: \(moves) moves with 2 accounts")
    }

    @Test("P1 bound: a past reset still marks the account out for the minimum time")
    func pastResetHasFloor() {
        let engine = ClaudeAccountEngine()
        var state = ClaudeAccountState()
        let slot = ClaudeAccount(id: "1", directory: "/s/1")
        _ = engine.markFailed(.usageLimit(recordID: "r", resetsAt: Self.start - 60, limitType: "seven_day", at: Self.start), on: slot, state: &state, now: Self.start)
        #expect((state.slots["1"]?.outUntil ?? 0) >= Self.start + engine.minimumOut)
        var probed = ClaudeAccountState()
        _ = engine.apply(.reading(ClaudeUsageReading(rejected: true, resetsAt: 0, limitType: nil, windows: [])), to: slot, state: &probed, now: Self.start)
        #expect((probed.slots["1"]?.outUntil ?? 0) >= Self.start + engine.minimumOut)
    }

    // MARK: P1-2 / both: probes never repeat on failure, never block a launch, never hold the lock

    @Test("P1 probe: five launches at once never probe in the launch itself")
    func launchesDoNotProbe() throws {
        let accounts = try TempAccounts(slots: 3, includeDefault: false)
        let prober = CountingProber(.failed("timeout"))
        let service = accounts.service(prober: prober, clock: FakeClock(Self.start))
        for index in 0..<5 { _ = service.accountForLaunch(session: "L\(index)", environment: [:]) }
        #expect(prober.calls == 0, "a launch waited for \(prober.calls) probes")
    }

    @Test("P1 probe: a failed probe is remembered: five refreshes probe each account once")
    func failedProbeRemembered() throws {
        let accounts = try TempAccounts(slots: 3, includeDefault: false)
        let clock = FakeClock(Self.start)
        let prober = CountingProber(.failed("timeout"))
        let service = accounts.service(prober: prober, clock: clock)
        for _ in 0..<5 {
            service.refreshStaleAccounts()
            clock.set(clock.now + 5)
        }
        #expect(prober.calls == 3, "probe calls: \(prober.calls)")
        // After the back-off they are tried again, once.
        clock.set(Self.start + 601)
        service.refreshStaleAccounts()
        #expect(prober.calls == 6)
    }

    @Test("P1 probe: no probe runs while the state lock is held (mover path)")
    func moverProbesOutsideLock() throws {
        let accounts = try TempAccounts(slots: 3, includeDefault: false)
        let prober = CountingProber(.failed("x"), lockPath: accounts.root.appendingPathComponent(".lock").path)
        let service = accounts.service(prober: prober, clock: FakeClock(Self.start))
        let slot1 = try #require(accounts.store.pool().first)
        let path = try accounts.transcript(recordID: "lk", resetsAt: Self.start + 3_600)
        let parking = ClaudeParkedSession(session: "S", from: "1", workspaceID: nil, surfaceID: nil, command: nil, at: Self.start)
        _ = service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: parking)
        #expect(prober.calls == 2)
        #expect(!prober.sawLockHeld, "a probe ran under the state lock")
    }

    @Test("P1 probe: a held lock makes the launch give up quickly instead of waiting")
    func busyLockGivesUp() throws {
        let accounts = try TempAccounts(slots: 2, includeDefault: false)
        var service = accounts.service(prober: CountingProber(.failed("x")), clock: FakeClock(Self.start))
        service.launchLockWait = 0.3
        let descriptor = open(accounts.root.appendingPathComponent(".lock").path, O_CREAT | O_RDWR, 0o600)
        defer { close(descriptor) }
        // Another process holds the lock; open() again so the lock is not ours.
        let blocker = Process()
        blocker.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        blocker.arguments = ["-c", "import fcntl,os,sys,time; f=os.open(sys.argv[1], os.O_RDWR); fcntl.flock(f, fcntl.LOCK_EX); print('locked', flush=True); time.sleep(5)", accounts.root.appendingPathComponent(".lock").path]
        let out = Pipe()
        blocker.standardOutput = out
        try blocker.run()
        defer { blocker.terminate() }
        _ = out.fileHandleForReading.availableData
        let began = Date()
        #expect(service.accountForLaunch(session: "L", environment: [:]) == nil)
        #expect(Date().timeIntervalSince(began) < 2, "launch waited \(Date().timeIntervalSince(began)) s")
    }

    @Test("P1 probe: a probe that ignores SIGTERM is killed at its deadline")
    func probeKilledAtDeadline() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-hang-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fake = folder.appendingPathComponent("claude")
        try "#!/bin/bash\ntrap '' TERM\nsleep 30\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        var probe = ClaudeAccountProbe(executable: fake.path)
        probe.timeout = 0.5
        let began = Date()
        #expect(probe.probe(ClaudeAccount(id: "1", directory: "/s/1")) == .failed("timeout"))
        #expect(Date().timeIntervalSince(began) < 5)
    }

    // MARK: P1-3 / both: a wake or a move respawns only the pane that still runs the session

    @Test("P1 wake: a parked entry is respawned only where that session still runs")
    func wakeChecksIdentity() {
        let entry = ClaudeParkedSession(session: "S", from: "1", workspaceID: "w", surfaceID: "p", command: "c", at: Self.start)
        #expect(entry.mayRespawn(paneSession: "S", agentRunning: true))
        #expect(!entry.mayRespawn(paneSession: "T", agentRunning: true), "another session runs there")
        #expect(!entry.mayRespawn(paneSession: nil, agentRunning: false), "the pane runs a shell or a build")
        #expect(!entry.mayRespawn(paneSession: "S", agentRunning: false), "the session's process is gone")
    }

    @Test("P1 wake: parks older than the longest window are dropped, not woken")
    func oldParksDropped() throws {
        let engine = ClaudeAccountEngine()
        let pool = [ClaudeAccount(id: "1", directory: "/s/1")]
        var state = ClaudeAccountState(parked: [
            ClaudeParkedSession(session: "old", from: "1", workspaceID: nil, surfaceID: "p", command: "c", at: Self.start - 9 * 86_400),
            ClaudeParkedSession(session: "new", from: "1", workspaceID: nil, surfaceID: "q", command: "c", at: Self.start - 3_600),
        ], wakeAt: Self.start)
        let woken = engine.wake(pool: pool, state: &state, now: Self.start).0.map(\.session)
        #expect(woken.map(\.session) == ["new"])
    }

    // MARK: P2 reproduced by the reviewers

    @Test("P2: an old limit record (3 days) is not acted on again")
    func staleRecordIgnored() throws {
        let accounts = try TempAccounts(slots: 2, includeDefault: false)
        let service = accounts.service(prober: CountingProber(.failed("x")), clock: FakeClock(Self.start))
        let line = #"{"uuid":"old","timestamp":"2026-11-09T16:00:00.000Z","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"rate_limit","quotaLimits":{"status":"rejected","resetsAt":1794323999,"rateLimitType":"seven_day"}}"#
        let path = try accounts.write(lines: [line], name: "old")
        let slot1 = try #require(accounts.store.pool().first)
        let parking = ClaudeParkedSession(session: "S", from: "1", workspaceID: nil, surfaceID: nil, command: nil, at: Self.start)
        let outcome = service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: parking)
        if case .move = outcome { Issue.record("a 3-day-old record moved the session") }
        #expect(accounts.store.peekState().slots["1"]?.outUntil == nil)
    }

    @Test("P2: a move counts as one placement on the target, not two")
    func moveCountedOnce() throws {
        let accounts = try TempAccounts(slots: 2, includeDefault: false)
        let clock = FakeClock(Self.start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        let path = try accounts.transcript(recordID: "dbl", resetsAt: clock.now + 3_600)
        let parking = ClaudeParkedSession(session: "S", from: "1", workspaceID: nil, surfaceID: nil, command: nil, at: clock.now)
        guard case let .move(recordID, target) = service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: parking) else {
            Issue.record("expected a move")
            return
        }
        service.finishMove(recordID: recordID, error: nil)
        var env = accounts.environment(on: target)
        env[ClaudeAccountStore.chosenVariable] = target.id
        _ = service.accountForLaunch(session: "S", environment: env)
        #expect(accounts.store.peekState().slots[target.id]?.placedSinceRead == 1)
    }

    @Test("P2: a restore preset on an account that is out is moved before its first turn")
    func presetOutAccountRepicked() throws {
        let accounts = try TempAccounts(slots: 2, includeDefault: false)
        let clock = FakeClock(Self.start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        try accounts.store.withState { $0.slots["1"] = ClaudeAccountSlotState(outUntil: Self.start + 86_400) }
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        var env = accounts.environment(on: slot1)
        env[ClaudeAccountStore.chosenVariable] = "1"
        #expect(service.accountForLaunch(session: "R", environment: env)?.id == "2")
        // With nothing else usable the preset stays (no worse than today).
        try accounts.store.withState { $0.slots["2"] = ClaudeAccountSlotState(outUntil: Self.start + 86_400) }
        #expect(service.accountForLaunch(session: "R2", environment: env)?.id == "1")
    }

    @Test("P2: state.json holds resume commands, so it is private (0600)")
    func stateFilePrivate() throws {
        let accounts = try TempAccounts(slots: 1, includeDefault: false)
        try accounts.store.withState { $0.wakeAt = 1 }
        let attributes = try FileManager.default.attributesOfItem(atPath: accounts.root.appendingPathComponent("state.json").path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test("P2: a rejected reading with no reset does not lose the account for ever")
    func rejectedWithoutResetReturns() {
        let engine = ClaudeAccountEngine()
        let slot = ClaudeAccount(id: "1", directory: "/s/1")
        var state = ClaudeAccountState()
        _ = engine.apply(.reading(ClaudeUsageReading(rejected: true, resetsAt: nil, limitType: nil, windows: [])), to: slot, state: &state, now: Self.start)
        let later = Self.start + 30 * 86_400
        #expect(engine.picker.isEligible(state.slots["1"]!, now: later) || !engine.staleAccounts(in: [slot], state: state, now: later).isEmpty)
        // A full window with no reset is not blocking for ever either.
        let full = ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [ClaudeUsageWindow(kind: "seven_day", utilization: 1, resetsAt: nil)])
        var fullState = ClaudeAccountState()
        _ = engine.apply(.reading(full), to: slot, state: &fullState, now: Self.start)
        #expect(engine.picker.earliestRelease(from: [slot], state: fullState, now: Self.start) != nil)
    }

    @Test("P2: a session on another kind of login (CLAUDE_CONFIG_DIR, API key) is not the default")
    func otherLoginsNotDefault() throws {
        let accounts = try TempAccounts(slots: 2)
        let pool = accounts.store.pool()
        #expect(accounts.store.account(in: [:], pool: pool)?.id == "default")
        #expect(accounts.store.account(in: ["CLAUDE_CONFIG_DIR": "/work/other-claude"], pool: pool) == nil)
        #expect(accounts.store.account(in: ["ANTHROPIC_API_KEY": "x"], pool: pool) == nil)
        #expect(accounts.store.account(in: ["CLAUDE_CODE_USE_BEDROCK": "1"], pool: pool) == nil)
    }
}
