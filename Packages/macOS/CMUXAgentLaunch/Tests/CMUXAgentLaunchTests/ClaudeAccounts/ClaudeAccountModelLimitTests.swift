import CMUXAgentLaunch
import Foundation
import Testing

/// Live run 2 (12 Nov 2026, 17:30 UTC): the default login hit its Fable limit, not its weekly
/// one. The real record (session 5b736c13, cut to the fields read): no `quotaLimits`,
/// `apiError` "model_requires_usage_credits", `rate_limit_info.rateLimitType`
/// "seven_day_overage_included", text "You've reached your Fable limit ... switch models
/// with /model". Opus still works on that login, so only Fable may be marked out.
@Suite("ClaudeAccountModelLimit")
struct ClaudeAccountModelLimitTests {
    static let now: Double = 1_794_504_632
    static let fableReply = #"{"uuid":"f-1","timestamp":"2026-11-12T17:30:14.000Z","type":"assistant","isSidechain":false,"message":{"model":"claude-fable-5-2"}}"#
    static let fableLimit = #"{"uuid":"35ac8ce9-0647-49e8-b3d9-d383f8dd67b1","timestamp":"2026-11-12T17:30:32.000Z","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"rate_limit","apiError":"model_requires_usage_credits","quotaLimits":null,"apiErrorParams":{"rate_limit_info":{"status":"rejected","resetsAt":1794949200,"rateLimitType":"seven_day_overage_included","overageStatus":"rejected","overageDisabledReason":"org_level_disabled","isUsingOverage":false}},"message":{"model":"<synthetic>"}}"#

    /// Runs the live case: a Fable session on the default login hits the Fable limit.
    static func liveCase() throws -> (TempAccounts, ClaudeAccountService, ClaudeAccountService.FailureOutcome) {
        let accounts = try TempAccounts(slots: 3)
        let clock = FakeClock(now)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let path = try accounts.write(lines: [fableReply, fableLimit], name: "fable")
        let parking = ClaudeParkedSession(session: "5b736c13", from: "default", workspaceID: nil, surfaceID: nil, command: nil, at: now)
        let outcome = service.handleFailure(transcriptPath: path, session: "5b736c13", environment: [:], parking: parking)
        return (accounts, service, outcome)
    }

    @Test("A Fable limit moves the Fable session but leaves the login usable for other models")
    func modelLimitIsModelOnly() throws {
        let (accounts, service, outcome) = try Self.liveCase()
        guard case let .move(_, target) = outcome else {
            Issue.record("expected a move, got \(outcome)")
            return
        }
        #expect(target.id != "default")
        #expect(accounts.store.peekState().slots["default"]?.outUntil == nil, "the whole login was marked out for a Fable limit")
        // A new launch (model not known at launch) can still use the default login.
        let slot = accounts.store.peekState().slots["default"] ?? ClaudeAccountSlotState()
        #expect(ClaudeAccountPicker().isEligible(slot, now: Self.now))
        #expect(service.accountForLaunch(session: "opus-launch", environment: [:]) != nil)
    }

    @Test("The Fable mark keeps Fable sessions off that login until its reset")
    func fableStaysOff() throws {
        let (accounts, _, _) = try Self.liveCase()
        let slot = try #require(accounts.store.peekState().slots["default"])
        #expect(slot.modelOutUntil?["fable"] == 1_794_949_200)
        let picker = ClaudeAccountPicker()
        #expect(!picker.isEligible(slot, now: Self.now, model: "fable"))
        #expect(picker.isEligible(slot, now: Self.now, model: "opus"))
        #expect(picker.isEligible(slot, now: 1_794_949_200, model: "fable"))
        #expect(accounts.log.contains { $0.contains("mark-out session=5b736c13 slot=default model=fable reason=seven_day_overage_included") })
    }

    @Test("14 Nov 06:04: a parked Fable session is never woken onto an account where only Fable is out")
    func wakeRespectsModelLimit() {
        let engine = ClaudeAccountEngine()
        let pool = [ClaudeAccount(id: "3", directory: "/s/3"), ClaudeAccount(id: "4", directory: "/s/4")]
        let fableReset = Self.now + 86_400
        var four = ClaudeAccountSlotState()
        four.modelOutUntil = ["fable": fableReset]
        var three = ClaudeAccountSlotState(outUntil: Self.now + 4 * 86_400)
        three.outSince = Self.now
        var state = ClaudeAccountState(slots: ["3": three, "4": four])
        // The Fable limit on account 4, every other account out: the session parks and the
        // wake waits for the Fable reset, not for "now".
        let failure = ClaudeTurnFailure.usageLimit(recordID: "r-fable", resetsAt: fableReset, limitType: "seven_day_overage_included", at: Self.now)
        let parking = ClaudeParkedSession(session: "F", from: "4", workspaceID: "w", surfaceID: "p", command: "c", at: Self.now)
        let (decision, _, _) = engine.decide(failure, session: "F", from: pool[1], pool: pool, parking: parking, state: &state, now: Self.now, model: "fable")
        #expect(decision.outcome == .parked)
        #expect(state.parked.map(\.model) == ["fable"])
        #expect(state.wakeAt == fableReset + engine.wakeDelay)
        // A wake forced early finds no account for Fable: the session stays parked. An Opus
        // session parked beside it goes to account 4, which is out for Fable only.
        state.parked.append(ClaudeParkedSession(session: "O", from: "3", workspaceID: "w", surfaceID: "q", command: "c", at: Self.now, model: "opus"))
        let (woken, events) = engine.wake(pool: pool, state: &state, now: Self.now + 600)
        #expect(woken.map(\.session.session) == ["O"] && woken.map(\.target.id) == ["4"])
        #expect(state.parked.map(\.session) == ["F"])
        #expect(events.contains { $0.kind == "wake" && $0.fields.contains { $0 == ("result", "still out") } })
        // After the Fable reset it wakes, on account 4.
        let later = engine.wake(pool: pool, state: &state, now: fableReset + 60).0
        #expect(later.map(\.target.id) == ["4"] && state.parked.isEmpty)
        // An entry parked by an older tool carries no model: it takes the family of the
        // model-only limit on the account it came from, and stays parked too.
        state.parked = [ClaudeParkedSession(session: "old", from: "4", workspaceID: "w", surfaceID: "p", command: "c", at: Self.now)]
        #expect(engine.wake(pool: pool, state: &state, now: Self.now + 600).0.isEmpty)
        #expect(state.parked.map(\.session) == ["old"])
    }

    @Test("14 Nov 17:37: a session with no reply yet hits the Fable limit; only Fable is marked out")
    func modelFromTheLimitMessage() throws {
        let limit = #"{"uuid":"9a43351d","timestamp":"2026-11-12T17:30:32.000Z","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"rate_limit","apiError":"model_requires_usage_credits","apiErrorParams":{"rate_limit_info":{"status":"rejected","resetsAt":1794949200,"rateLimitType":"seven_day_overage_included"}},"message":{"model":"<synthetic>","content":[{"type":"text","text":"You've hit your Fable limit · resets Nov 19 at 12pm (Europe/Lisbon)"}]}}"#
        #expect(ClaudeUsageReader.limitModelFamily(transcriptLines: [limit]) == "fable")
        let fiveHour = limit.replacingOccurrences(of: "your Fable limit", with: "your 5-hour limit")
        #expect(ClaudeUsageReader.limitModelFamily(transcriptLines: [fiveHour]) == nil)
        #expect(ClaudeUsageReader.limitModelFamily(transcriptLines: [limit.replacingOccurrences(of: "Fable limit", with: "weekly limit")]) == nil)
        #expect(ClaudeUsageReader.limitModelFamily(transcriptLines: [limit, Self.fableReply]) == nil)
        // Through the mover: the account stays usable for other models.
        let accounts = try TempAccounts(slots: 3)
        let clock = FakeClock(Self.now)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let path = try accounts.write(lines: [limit], name: "new-session")
        let parking = ClaudeParkedSession(session: "b129308e", from: "default", workspaceID: nil, surfaceID: nil, command: nil, at: Self.now)
        guard case .move = service.handleFailure(transcriptPath: path, session: "b129308e", environment: [:], parking: parking) else {
            Issue.record("expected a move"); return
        }
        let slot = try #require(accounts.store.peekState().slots["default"])
        #expect(slot.outUntil == nil && slot.modelOutUntil?["fable"] == 1_794_949_200)
    }

    @Test("Model family read from the session's last real reply")
    func modelFamily() {
        #expect(ClaudeUsageReader.lastModelFamily(transcriptLines: [Self.fableReply, Self.fableLimit]) == "fable")
        #expect(ClaudeUsageReader.lastModelFamily(transcriptLines: [Self.fableLimit]) == nil)
        #expect(ClaudeUsageReader.isModelScoped(limitType: "seven_day_overage_included", apiError: "model_requires_usage_credits"))
        #expect(!ClaudeUsageReader.isModelScoped(limitType: "seven_day", apiError: "usage_limit_reached"))
    }
}
