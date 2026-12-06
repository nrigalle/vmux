import CMUXAgentLaunch
import Darwin
import Foundation
import Testing

/// Live run 1 in the owner's Vmux (12 Nov 2026, 16:52 UTC): the move worked, but slot 1's limit
/// was marked on the default login, and `left-running` listed another Claude's processes.
@Suite("ClaudeAccountLiveRun1")
struct ClaudeAccountLiveRun1Tests {
    static let start: Double = 1_794_502_350

    @Test("The failed session's account comes from its own launch capture, not the mover's environment")
    func accountFromCapturedLaunch() throws {
        let accounts = try TempAccounts(slots: 3)
        let pool = accounts.store.pool()
        let slot1 = accounts.root.appendingPathComponent("1").path
        // The live case: the mover had no slot variable; the session was launched on slot 1.
        let env = ClaudeAccountStore.failedProcessEnvironment(captured: [ClaudeAccountStore.slotVariable: slot1], event: [:])
        #expect(env.flatMap { accounts.store.account(in: $0, pool: pool) }?.id == "1")
        // A capture without the slot variable is the default login.
        let none = ClaudeAccountStore.failedProcessEnvironment(captured: [:], event: [:])
        #expect(none.flatMap { accounts.store.account(in: $0, pool: pool) }?.id == "default")
        // The mover's own slot variable (another Claude's) never overrides the capture.
        let other = ClaudeAccountStore.failedProcessEnvironment(captured: [:], event: [ClaudeAccountStore.slotVariable: accounts.root.appendingPathComponent("3").path])
        #expect(other.flatMap { accounts.store.account(in: $0, pool: pool) }?.id == "default")
        // Nothing known: unknown, not the default.
        #expect(ClaudeAccountStore.failedProcessEnvironment(captured: nil, event: [:]) == nil)
    }

    @Test("Live replay: slot 1's real limit marks slot 1 out, not the default login")
    func liveReplayMarksSlot1() throws {
        let accounts = try TempAccounts(slots: 3)
        let clock = FakeClock(Self.start)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let path = try accounts.transcript(recordID: "53446bf4", resetsAt: 1_794_711_600, at: Self.start - 2)
        let slot1 = accounts.root.appendingPathComponent("1").path
        let env = ClaudeAccountStore.failedProcessEnvironment(captured: [ClaudeAccountStore.slotVariable: slot1], event: [:])
        let parking = ClaudeParkedSession(session: "0b9afae6", from: "1", workspaceID: nil, surfaceID: nil, command: nil, at: Self.start)
        guard case let .move(_, target) = service.handleFailure(transcriptPath: path, session: "0b9afae6", environment: env, parking: parking) else {
            Issue.record("expected a move")
            return
        }
        let state = accounts.store.peekState()
        #expect(state.slots["1"]?.outUntil == 1_794_711_600)
        #expect(state.slots["default"]?.outUntil == nil, "the default login was blamed")
        #expect(target.id != "1")
        #expect(accounts.log.contains { $0.contains("mark-out session=0b9afae6 slot=1 ") })
    }

    @Test("An unknown account marks nothing and moves nothing")
    func unknownAccountIgnored() throws {
        let accounts = try TempAccounts(slots: 2)
        let service = accounts.service(prober: LyingProber(clock: FakeClock(Self.start)), clock: FakeClock(Self.start))
        let path = try accounts.transcript(recordID: "u", resetsAt: Self.start + 3_600, at: Self.start)
        let parking = ClaudeParkedSession(session: "S", from: "?", workspaceID: nil, surfaceID: nil, command: nil, at: Self.start)
        #expect(service.handleFailure(transcriptPath: path, session: "S", environment: nil, parking: parking) == .ignored("account unknown"))
        #expect(accounts.store.peekState().slots.values.allSatisfy { $0.outUntil == nil })
    }

    @Test("The failed process is the hook record's, never the caller's CMUX_CLAUDE_PID")
    func failedProcessFromRecord() {
        let mine = getpid()
        let started = ClaudeAccountProcessIdentity.startSeconds(of: mine)
        #expect(started != nil)
        // Live case: the record names a process that is gone; the caller's own Claude is alive.
        let gone: Int32 = 999_999
        #expect(ClaudeAccountProcessIdentity.failedProcessPID(recordPID: gone, recordStartSeconds: 1, eventPID: mine, startSeconds: ClaudeAccountProcessIdentity.startSeconds(of:)) == nil)
        // The record's process, alive with the same start time.
        #expect(ClaudeAccountProcessIdentity.failedProcessPID(recordPID: mine, recordStartSeconds: started, eventPID: 1, startSeconds: ClaudeAccountProcessIdentity.startSeconds(of:)) == mine)
        // A recycled pid (another start time) is not that process.
        #expect(ClaudeAccountProcessIdentity.failedProcessPID(recordPID: mine, recordStartSeconds: (started ?? 0) - 100, eventPID: nil, startSeconds: ClaudeAccountProcessIdentity.startSeconds(of:)) == nil)
    }

    @Test("reset clears a wrong out mark and logs it")
    func resetClearsWrongMark() throws {
        let accounts = try TempAccounts(slots: 1)
        let service = accounts.service(prober: LyingProber(clock: FakeClock(Self.start)), clock: FakeClock(Self.start))
        try accounts.store.withState { $0.slots["default"] = ClaudeAccountSlotState(outUntil: 1_794_711_600, outReason: "seven_day") }
        #expect(service.resetAccount("default", reason: "live run 1 blamed the wrong account"))
        #expect(accounts.store.peekState().slots["default"]?.outUntil == nil)
        #expect(accounts.log.contains { $0.contains(" reset slot=default was-out-until=2026-11-15T03:00:00Z ") })
        #expect(!service.resetAccount("9", reason: "x"))
    }
}
