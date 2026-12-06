import CMUXAgentLaunch
import Foundation
import Testing

/// The live failure of 6 Dec 2026, 14:31-14:33Z on the polygon team's lead (session e6306aa5),
/// from `~/.vmux/claude-accounts/switch.log`:
///   14:33:18Z launch-keep session=e6306aa5 slot=1          (relaunched there by seat_move.sh)
///   14:33:27Z watch-move session=e6306aa5 record=cd413674
///   14:33:27Z mark-out session=e6306aa5 slot=1 reason=seven_day reset=2026-12-08T21:00:00Z
///   14:33:27Z move session=e6306aa5 from=1 to=3              (on claude-opus-5-5)
/// Record cd413674 was written at 14:32:09.277Z by the earlier process on `default` (its weekly
/// reset is Dec 8 21:00Z), and the seat was launched on claude-fable-5-2 while slots 1 and 4
/// still had Fable. Also: the seat had been started as `claude --session-id <id>` with no hooks.
@Suite("ClaudeAccountLiveRotation2")
struct ClaudeAccountLiveRotation2Tests {
    static let session = "e6306aa5-41ec-494d-8146-e2f69b6f80da"
    static let record = "cd413674-ff2b-4c5e-b961-7f169fddc8bf"
    /// 14:32:09.277Z, 14:33:18Z, 14:33:27Z on 6 Dec 2026.
    static let recordAt: Double = 1_796_567_529.277
    static let relaunchAt: Double = 1_796_567_598
    static let watchAt: Double = 1_796_567_607
    /// Default's weekly reset, Dec 8 21:00Z.
    static let defaultReset: Double = 1_796_763_600

    /// The live limit record, cut to the fields the reader uses (keys and values as written).
    static let limitLine = #"{"uuid":"cd413674-ff2b-4c5e-b961-7f169fddc8bf","timestamp":"2026-12-06T14:32:09.277Z","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"rate_limit","apiError":"usage_limit_reached","quotaLimits":{"status":"rejected","resetsAt":1796763600,"unifiedRateLimitFallbackAvailable":false,"rateLimitType":"seven_day","overageStatus":"rejected","overageDisabledReason":"org_level_disabled","upgradePaths":["overage"],"isUsingOverage":false},"apiErrorParams":{"rate_limit_info":{"status":"rejected","resetsAt":1796763600,"rateLimitType":"seven_day","overageStatus":"rejected","overageDisabledReason":"org_level_disabled","isUsingOverage":false}},"message":{"model":"<synthetic>","content":[{"type":"text","text":"You've hit your weekly limit · resets Dec 8 at 10pm (Europe/Paris)"}]}}"#
    /// Its last real reply before the limit (claude-opus-5-5 since 5 Dec).
    static let opusReply = #"{"uuid":"o-1","timestamp":"2026-12-06T14:31:50.000Z","type":"assistant","isSidechain":false,"message":{"model":"claude-opus-5-5"}}"#

    /// Pool default, 1-4 with the live readings of 13:12Z and the Fable marks of that day
    /// (default, 2, 3 out of Fable; 1 and 4 have it), on a store at the watcher's clock.
    static func liveStore() throws -> (TempAccounts, ClaudeAccountService) {
        let accounts = try TempAccounts(slots: 4)
        try accounts.store.withState { state in
            let live: [(String, Double, Double, Bool)] = [
                ("default", 0.98, defaultReset, true), ("1", 0.06, 1_797_130_800, false),
                ("2", 0.59, 1_796_922_000, true), ("3", 0.72, 1_796_904_000, true), ("4", 0.00, 1_797_159_600, false),
            ]
            for (id, used, reset, fableOut) in live {
                var slot = ClaudeAccountSlotState(reading: ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [
                    ClaudeUsageWindow(kind: "seven_day", utilization: used, resetsAt: reset),
                ]), readAt: watchAt, probedAt: watchAt)
                if fableOut { slot.modelOutUntil = ["fable": 1_796_922_000] }
                state.slots[id] = slot
            }
        }
        let clock = FakeClock(watchAt)
        return (accounts, accounts.service(prober: TableProber(answers: [:]), clock: clock))
    }

    /// The watcher's call at 14:33:27Z on the relaunched process (slot 1, started 14:33:18Z).
    static func watcherCall(processStart: Double?, launchModel: String?) throws -> (TempAccounts, ClaudeAccountService.FailureOutcome) {
        let (accounts, service) = try liveStore()
        let path = try accounts.write(lines: [opusReply, limitLine], name: "lead")
        let slot1 = ClaudeAccount(id: "1", directory: accounts.root.appendingPathComponent("1").path)
        let parking = ClaudeParkedSession(session: session, from: "1", workspaceID: "w", surfaceID: "s", command: "c", at: watchAt)
        let outcome = service.handleFailure(transcriptPath: path, session: session, environment: accounts.environment(on: slot1), parking: parking, processStart: processStart, launchModel: launchModel)
        return (accounts, outcome)
    }

    @Test("14:33:27Z: a limit record written before the relaunched process started is not charged to slot 1")
    func staleRecordAfterRelaunch() throws {
        let (accounts, outcome) = try Self.watcherCall(processStart: Self.relaunchAt, launchModel: "claude-fable-5-2")
        #expect(outcome == .ignored("record older than the process"))
        #expect(accounts.store.peekState().slots["1"]?.outUntil == nil, "slot 1 was marked out for default's limit")
        #expect(accounts.log.contains { $0.contains("ignored session=\(Self.session) slot=1 reason=\"record written before the running process started\" record=\(Self.record)") })
        #expect(!accounts.log.contains { $0.contains("mark-out") || $0.contains(" move ") })
    }

    @Test("Negative control: without the process start the same call marks slot 1 out, as the installed app did")
    func staleRecordControl() throws {
        let (accounts, _) = try Self.watcherCall(processStart: nil, launchModel: nil)
        #expect(accounts.store.peekState().slots["1"]?.outUntil == Self.defaultReset)
        #expect(accounts.log.contains { $0.contains("mark-out session=\(Self.session) slot=1 reason=seven_day reset=2026-12-08T21:00:00Z record=\(Self.record)") })
    }

    @Test("A real limit on slot 1 for the Fable-launched seat now on Opus: it moves to slot 4 on Fable, not to 3 on Opus")
    func fableLaunchGoesBackToFable() throws {
        // The same record charged to slot 1 by a process that wrote it (started before it).
        let (accounts, outcome) = try Self.watcherCall(processStart: Self.recordAt - 600, launchModel: "claude-fable-5-2")
        guard case let .move(recordID, target) = outcome else {
            Issue.record("expected a move, got \(outcome)")
            return
        }
        #expect(target.id == "4")
        let service = accounts.service(prober: TableProber(answers: [:]), clock: FakeClock(Self.watchAt))
        #expect(service.movedModel(recordID: recordID) == "claude-fable-5-2")
        #expect(accounts.log.contains { $0.contains("move session=\(Self.session) from=1 to=4") })
    }

    @Test("Without its launch model the same session stays an Opus one: soonest reset with room, slot 3")
    func opusSessionKeepsOpus() throws {
        let (_, outcome) = try Self.watcherCall(processStart: Self.recordAt - 600, launchModel: nil)
        guard case let .move(_, target) = outcome else {
            Issue.record("expected a move, got \(outcome)")
            return
        }
        #expect(target.id == "3")
    }

    // MARK: Sessions with no hooks

    @Test("The process table finds a first launch by --session-id, as the seat was started")
    func sessionIdLaunchIsFound() {
        let argv = ["/Users/u/.local/bin/claude", "--session-id", Self.session, "--model", "claude-fable-5-2"]
        let env = ["CMUX_SURFACE_ID": "189879C2-7C53-402A-A6F5-29B6CECA5528", "CMUX_WORKSPACE_ID": "W"]
        let found = ClaudeAccountProcessIdentity.liveClaudeProcesses(pids: [42], read: { _ in (argv, env) }, startSeconds: { _ in 1_796_600_000 })
        #expect(found[Self.session]?.pid == 42)
        #expect(found[Self.session]?.arguments == argv)
        #expect(ClaudeAccountProcessIdentity.launchedSession(arguments: ["claude", "--session-id=abc"]) == "abc")
        #expect(ClaudeAccountProcessIdentity.launchedSession(arguments: ["node", "--session-id", "abc"]) == nil)
    }

    @Test("Adoption: only pane processes no hook record tracks; transcript found by session id; launch model read")
    func adoptionPicksUnmanaged() throws {
        let pane = ["CMUX_SURFACE_ID": "S", "CMUX_WORKSPACE_ID": "W"]
        let live = [
            "a": ClaudeLiveProcess(pid: 1, startSeconds: 1, environment: pane),
            "b": ClaudeLiveProcess(pid: 2, startSeconds: 1, environment: pane),
            "c": ClaudeLiveProcess(pid: 3, startSeconds: 1, environment: [:]),
        ]
        #expect(ClaudeAccountAdoption.unmanaged(live, tracked: ["b"]).map(\.session) == ["a"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("adopt-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("projects/-Users-u-proj")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "{}\n".write(to: folder.appendingPathComponent("\(Self.session).jsonl"), atomically: true, encoding: .utf8)
        #expect(ClaudeAccountAdoption.transcript(session: Self.session, configRoot: root) == folder.appendingPathComponent("\(Self.session).jsonl").path)
        #expect(ClaudeAccountAdoption.transcript(session: "missing", configRoot: root) == nil)
        #expect(ClaudeAccountAdoption.launchModel(arguments: ["claude", "--session-id", "x", "--model", "claude-fable-5-2"]) == "claude-fable-5-2")
        #expect(ClaudeAccountAdoption.launchModel(arguments: ["claude", "--model=opus"]) == "opus")
        #expect(ClaudeAccountAdoption.launchModel(arguments: ["claude"]) == nil)
    }
}
