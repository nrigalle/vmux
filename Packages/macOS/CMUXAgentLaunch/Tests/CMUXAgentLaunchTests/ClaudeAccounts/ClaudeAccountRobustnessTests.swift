import CMUXAgentLaunch
import Foundation
import Testing

/// Robustness pass (12 Nov 2026, 18:35 UTC on): the failures seen with the stopgap watcher.
/// Each test states the live case it replays; the "old rule" helpers are the stopgap's code.
@Suite("ClaudeAccountRobustness")
struct ClaudeAccountRobustnessTests {
    static let start: Double = 1_794_504_700

    /// The stopgap watcher's pre-filter (`tail -n 6 | grep '"status":"rejected"'`).
    static func oldTailFilter(_ lines: [String]) -> Bool {
        lines.suffix(6).contains { $0.contains(#""status":"rejected""#) }
    }

    /// The lines Claude wrote after the limit record of session 0565f39e at 17:30:41 (types
    /// and order from the real transcript, contents cut): eight lines in the same second.
    static let linesAfterLimit = [
        #"{"type":"system","subtype":"turn_duration","isSidechain":false,"durationMs":900}"#,
        #"{"type":"last-prompt","lastPrompt":"x","leafUuid":"l","sessionId":"s"}"#,
        #"{"type":"ai-title","aiTitle":"t","sessionId":"s"}"#,
        #"{"type":"mode","mode":"default","sessionId":"s"}"#,
        #"{"type":"permission-mode","permissionMode":"bypassPermissions","sessionId":"s"}"#,
        #"{"type":"session-owner","sessionId":"s"}"#,
        #"{"type":"atis-latch","atis":true,"sessionId":"s"}"#,
        #"{"type":"file-history-snapshot","isSnapshotUpdate":false,"snapshot":{}}"#,
    ]

    /// A real-limit record written at `at`, resetting at `resetsAt`.
    static func limitLine(_ id: String, at: Double, resetsAt: Double) -> String {
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: at))
        return #"{"uuid":"\#(id)","timestamp":"\#(stamp)","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"rate_limit","quotaLimits":{"status":"rejected","resetsAt":\#(resetsAt),"rateLimitType":"seven_day"}}"#
    }

    static func parking(_ session: String, from: String, at: Double) -> ClaudeParkedSession {
        ClaudeParkedSession(session: session, from: from, workspaceID: "W", surfaceID: "P", command: "claude --resume \(session)", at: at)
    }

    @Test("Failure 1: a limit record followed by 8 lines is found (the 6-line tail missed it)")
    func limitFollowedByManyLinesIsFound() {
        let lines = [Self.limitLine("fd7e23ae", at: Self.start, resetsAt: Self.start + 86_400)] + Self.linesAfterLimit
        #expect(!Self.oldTailFilter(lines), "the stopgap's filter must miss this case, as it did live")
        let found = ClaudeAccountEngine().pendingFailure(transcriptLines: lines, state: ClaudeAccountState(), now: Self.start + 5)
        #expect(found?.recordID == "fd7e23ae")
        // A session that went on after its limit is left alone.
        let wentOn = lines + [#"{"uuid":"ok","type":"assistant","isSidechain":false,"message":{"model":"claude-opus-5-5"}}"#]
        #expect(ClaudeAccountEngine().pendingFailure(transcriptLines: wentOn, state: ClaudeAccountState(), now: Self.start + 5) == nil)
        // A burst 429 at the end is never pending (amendment A).
        #expect(ClaudeAccountEngine().pendingFailure(transcriptLines: [ClaudeAccountFixtures.transcriptBurst429], state: ClaudeAccountState(), now: Self.start) == nil)
    }

    @Test("Failure 2: a refused respawn is tried again, 4 times at most, then given up")
    func refusedMoveIsRetriedBounded() throws {
        let accounts = try TempAccounts(slots: 3, includeDefault: false)
        let clock = FakeClock(Self.start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        let path = try accounts.transcript(recordID: "76954738", resetsAt: Self.start + 86_400, at: Self.start)
        var moves = 0
        // The live case (fc59b961, 18:29:39): every respawn refused with a broken pipe.
        for round in 0..<40 {
            clock.set(Self.start + Double(round) * 10)
            if round > 0 { #expect((service.pendingFailure(transcriptPath: path) != nil) == (moves < 4), "round \(round)") }
            guard case let .move(recordID, _) = service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: Self.parking("S", from: "1", at: clock.now)) else { continue }
            moves += 1
            // Asked again at once, before the mover reported: one mover only.
            if case .move = service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: Self.parking("S", from: "1", at: clock.now)) {
                Issue.record("two movers got the same record at once")
            }
            service.finishMove(recordID: recordID, error: "respawn refused: Failed to write to socket (Broken pipe, errno 32)")
        }
        #expect(moves == 4)
        #expect(accounts.log.filter { $0.contains(" move-failed ") }.count == 4)
        #expect(accounts.log.filter { $0.contains(" move-gave-up ") }.count == 1)
        // The failed account was marked out once, at the first try.
        #expect(accounts.log.filter { $0.contains(" mark-out ") }.count == 1)
    }

    @Test("Failure 2: a retry that works ends the retries; a done move is never made again")
    func retryThatWorksEnds() throws {
        let accounts = try TempAccounts(slots: 2, includeDefault: false)
        let clock = FakeClock(Self.start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        let path = try accounts.transcript(recordID: "cb422afc", resetsAt: Self.start + 86_400, at: Self.start)
        let ask = { service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: Self.parking("S", from: "1", at: clock.now)) }
        guard case let .move(first, _) = ask() else { Issue.record("expected a move"); return }
        service.finishMove(recordID: first, error: "respawn refused")
        clock.set(Self.start + 3)
        if case .move = ask() { Issue.record("retried before the retry delay") }
        clock.set(Self.start + 10)
        guard case let .move(second, target) = ask() else { Issue.record("expected a retry"); return }
        #expect(target.id == "2")
        service.finishMove(recordID: second, error: nil)
        clock.set(Self.start + 3_600)
        #expect(service.pendingFailure(transcriptPath: path) == nil)
        if case .move = ask() { Issue.record("a done move was made again") }
        // One placement on the target, whatever the number of tries.
        #expect(accounts.store.peekState().slots["2"]?.placedSinceRead == 1)
    }

    @Test("Failure 2: a mover killed before it reported is replaced after 60 s, not before")
    func lostMoverIsReplaced() throws {
        let accounts = try TempAccounts(slots: 2, includeDefault: false)
        let clock = FakeClock(Self.start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        let path = try accounts.transcript(recordID: "lost", resetsAt: Self.start + 86_400, at: Self.start)
        let ask = { service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: Self.parking("S", from: "1", at: clock.now)) }
        guard case .move = ask() else { Issue.record("expected a move"); return }
        clock.set(Self.start + 30)
        #expect(service.pendingFailure(transcriptPath: path) == nil)
        clock.set(Self.start + 61)
        #expect(service.pendingFailure(transcriptPath: path)?.recordID == "lost")
        guard case .move = ask() else { Issue.record("expected the lost move to be made again"); return }
    }

    @Test("Failure 3: a second limit one minute after a move moves again; the third parks (bound B)")
    func secondLimitSoonAfterMovesAgain() throws {
        let accounts = try TempAccounts(slots: 3, includeDefault: false)
        let clock = FakeClock(Self.start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        var outcomes: [String] = []
        // The stopgap's 600 s cooldown would have skipped rounds 2 and 3 (60 s apart).
        for (round, slot) in ["1", "2", "3"].enumerated() {
            clock.set(Self.start + Double(round) * 60)
            let from = try #require(accounts.store.pool().first { $0.id == slot })
            let path = try accounts.transcript(recordID: "limit-\(slot)", resetsAt: Self.start + 86_400, at: clock.now)
            #expect(service.pendingFailure(transcriptPath: path)?.recordID == "limit-\(slot)")
            switch service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: from), parking: Self.parking("S", from: slot, at: clock.now)) {
            case let .move(recordID, target):
                outcomes.append("move:\(target.id)")
                service.finishMove(recordID: recordID, error: nil)
            case .parked: outcomes.append("park")
            default: outcomes.append("other")
            }
        }
        #expect(outcomes == ["move:2", "move:3", "park"])
    }

    @Test("A limit found an hour late still moves while its reset is ahead; past its reset it is history")
    func oldRecordWithResetAheadStillActs() throws {
        let accounts = try TempAccounts(slots: 2, includeDefault: false)
        let clock = FakeClock(Self.start + 3_600)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        // The watcher was down (reboot) while the session sat at its limit.
        let ahead = try accounts.transcript(recordID: "ahead", resetsAt: Self.start + 86_400, at: Self.start)
        let past = try accounts.transcript(recordID: "past", resetsAt: Self.start + 600, at: Self.start)
        #expect(service.pendingFailure(transcriptPath: ahead)?.recordID == "ahead")
        #expect(service.pendingFailure(transcriptPath: past) == nil)
    }

    @Test("A parked session the wake could not restart is decided again; one it restarted is closed")
    func wakeFailureIsRecovered() throws {
        let accounts = try TempAccounts(slots: 1, includeDefault: false)
        let clock = FakeClock(Self.start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let slot1 = try #require(accounts.store.pool().first)
        let reset = Self.start + 7_200
        let path = try accounts.transcript(recordID: "parked", resetsAt: reset, at: Self.start)
        guard case .parked = service.handleFailure(transcriptPath: path, session: "S", environment: accounts.environment(on: slot1), parking: Self.parking("S", from: "1", at: clock.now)) else {
            Issue.record("expected a park"); return
        }
        // Parked and waiting: nothing to do at each scan.
        clock.set(Self.start + 600)
        #expect(service.pendingFailure(transcriptPath: path) == nil)
        clock.set(reset + 61)
        let woken = try #require(service.wakeIfDue())
        #expect(woken.map(\.session.session) == ["S"])
        // The wake's respawn failed: the record is pending again, for the mover.
        service.finishWake(session: "S", on: woken[0].target, error: "respawn refused")
        #expect(service.pendingFailure(transcriptPath: path)?.recordID == "parked")
        // It worked: closed for good.
        service.finishWake(session: "S", on: woken[0].target, error: nil)
        #expect(service.pendingFailure(transcriptPath: path) == nil)
        #expect(accounts.store.peekState().decisions["parked"]?.done == true)
    }

    @Test("A state file written before the robustness pass (no attempts field) still loads")
    func olderStateLoads() throws {
        let json = #"{"decisions":{"r":{"acknowledged":false,"at":1,"done":false,"from":"default","outcome":"failed","session":"S","to":"3"}},"parked":[],"placements":{},"slots":{}}"#
        let state = try JSONDecoder().decode(ClaudeAccountState.self, from: Data(json.utf8))
        let decision = try #require(state.decisions["r"])
        #expect(decision.attempts == nil)
        // An older failed decision counts as one try: it may be tried again.
        #expect(ClaudeAccountEngine().mayRetry(decision, state: state, now: 100))
    }
}
