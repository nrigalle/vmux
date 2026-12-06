import CMUXAgentLaunch
import Foundation
import Testing

/// The owner's account rule (6 Dec 2026), red on the code before it:
/// 1. a Fable session at its Fable limit moves to an account that still has Fable;
/// 2. with no Fable left anywhere it runs Opus, automatically;
/// 3. any placement takes the account whose 7-day window resets soonest and still has room.
/// This file uses only APIs that existed before the fix, so it runs on both trees; the
/// assertions on the new APIs are in ``ClaudeAccountOwnerRuleAPITests``.
@Suite("ClaudeAccountOwnerRule")
struct ClaudeAccountOwnerRuleTests {
    typealias M = ClaudeAccountModelLimitTests
    static let opus = "claude-opus-5-5"
    static let fableRecord = "35ac8ce9-0647-49e8-b3d9-d383f8dd67b1"
    static let session = "5b736c13"

    // MARK: The shared case table (same file as the team's account_pick.py tests)

    /// One case of `TestFixtures/claude-account-owner-rule.json`, decoded into pool and state.
    struct TableCase {
        let name: String
        let pool: [ClaudeAccount]
        let state: ClaudeAccountState
        let expect: [String: Any]
    }

    /// The case table and its clock and ceiling. Times in the file are hours from `now`.
    static func table() throws -> (now: Double, ceiling: Double, cases: [TableCase]) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../TestFixtures/claude-account-owner-rule.json").standardized
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let now = try #require(root["now"] as? Double)
        let ceiling = try #require(root["ceiling"] as? Double)
        let at = { (hours: Any?) -> Double? in (hours as? Double).map { now + $0 * 3_600 } }
        let cases = try #require(root["cases"] as? [[String: Any]]).map { item -> TableCase in
            let ids = item["pool"] as? [String] ?? []
            let slots = item["slots"] as? [String: [String: Any]] ?? [:]
            var state = ClaudeAccountState()
            for (id, spec) in slots where spec["unread"] as? Bool != true {
                let windows = (spec["windows"] as? [[String: Any]] ?? []).map {
                    ClaudeUsageWindow(kind: $0["kind"] as? String ?? "", utilization: $0["used"] as? Double ?? 0, resetsAt: at($0["resetH"]))
                }
                var slot = ClaudeAccountSlotState(
                    reading: ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: windows),
                    readAt: at(spec["readAtH"]) ?? now, outUntil: at(spec["outUntilH"]),
                    needsLoginSince: at(spec["needsLoginSinceH"]), placedSinceRead: spec["placedSinceRead"] as? Int ?? 0
                )
                if let marks = spec["modelOutUntilH"] as? [String: Double] { slot.modelOutUntil = marks.mapValues { now + $0 * 3_600 } }
                state.slots[id] = slot
            }
            let pool = ids.map { $0 == "default" ? ClaudeAccount.defaultLogin : ClaudeAccount(id: $0, directory: "/slots/\($0)") }
            return TableCase(name: item["name"] as? String ?? "?", pool: pool, state: state, expect: item["expect"] as? [String: Any] ?? [:])
        }
        return (now, ceiling, cases)
    }

    @Test("Every case of the shared table: the pick for Opus and for Fable follows the owner's rule")
    func caseTable() throws {
        let (now, ceiling, cases) = try Self.table()
        var picker = ClaudeAccountPicker()
        picker.nearlyFull = ceiling
        #expect(cases.count >= 14)
        for item in cases {
            let opus = picker.pick(from: item.pool, state: item.state, now: now)?.id
            let fable = picker.pick(from: item.pool, state: item.state, now: now, model: "fable")?.id
            #expect(opus == item.expect["opus"] as? String, "\(item.name): Opus pick")
            #expect(fable == item.expect["fable"] as? String, "\(item.name): Fable pick")
        }
    }

    // MARK: A limit hit mid-session

    /// Accounts default, 1, 2 with fresh 7-day readings `used` resetting `resetH` hours from
    /// the live case's clock, and Fable marked out where `fableOut` says; then the live Fable
    /// limit of 12 Nov on the default login, for a team seat (`inPlace`) or not.
    static func fableLimit(
        _ readings: [String: (used: Double, resetH: Double)], fableOut: Set<String>, inPlace: String?
    ) throws -> (TempAccounts, ClaudeAccountService.FailureOutcome) {
        let accounts = try TempAccounts(slots: 2)
        let clock = FakeClock(M.now)
        try accounts.store.withState { state in
            for (id, reading) in readings {
                var slot = ClaudeAccountSlotState(reading: ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [
                    ClaudeUsageWindow(kind: "seven_day", utilization: reading.used, resetsAt: M.now + reading.resetH * 3_600),
                ]), readAt: M.now, probedAt: M.now)
                if fableOut.contains(id) { slot.modelOutUntil = ["fable": M.now + 50 * 3_600] }
                state.slots[id] = slot
            }
        }
        let service = accounts.service(prober: TableProber(answers: [:]), clock: clock)
        let path = try accounts.write(lines: [M.fableReply, M.fableLimit], name: "fable")
        let parking = ClaudeParkedSession(session: session, from: "default", workspaceID: "w", surfaceID: "p", command: "c", at: M.now)
        let outcome = service.handleFailure(transcriptPath: path, session: session, environment: [:], parking: parking, inPlaceModel: inPlace)
        return (accounts, outcome)
    }

    @Test("Rule 1: a team seat at its Fable limit moves to the account that still has Fable, never Opus in place")
    func teamSeatMovesToFable() throws {
        let (accounts, outcome) = try Self.fableLimit(["default": (0.30, 20), "1": (0.40, 30), "2": (0.20, 90)], fableOut: ["1"], inPlace: Self.opus)
        guard case let .move(_, target) = outcome else {
            Issue.record("expected a move to the account with Fable left, got \(outcome)")
            return
        }
        #expect(target.id == "2")
        #expect(accounts.log.contains { $0.contains("move session=\(Self.session) from=default to=2") && !$0.contains("model=") })
    }

    @Test("Rule 2: outside a team, no Fable left anywhere: the session moves on Opus to the soonest reset, never parks")
    func noFableMovesOnOpus() throws {
        let (accounts, outcome) = try Self.fableLimit(["default": (0.30, 40), "1": (0.40, 12), "2": (0.20, 90)], fableOut: ["1", "2"], inPlace: nil)
        guard case let .move(_, target) = outcome else {
            Issue.record("expected a move on Opus, got \(outcome)")
            return
        }
        #expect(target.id == "1")
        #expect(accounts.log.contains { $0.contains("move session=\(Self.session) from=default to=1 model=\(Self.opus)") })
        #expect(accounts.store.peekState().parked.isEmpty)
    }

    @Test("Rule 2: a team seat with no Fable left whose own account resets soonest switches to Opus in place")
    func teamSeatSwitchesInPlaceWhenItsAccountIsSoonest() throws {
        let (_, outcome) = try Self.fableLimit(["default": (0.30, 10), "1": (0.40, 30), "2": (0.20, 90)], fableOut: ["1", "2"], inPlace: Self.opus)
        guard case let .switchModel(recordID, account, model) = outcome else {
            Issue.record("expected a switch in place, got \(outcome)")
            return
        }
        #expect(recordID == Self.fableRecord && account.id == "default" && model == Self.opus)
    }

    @Test("Rules 2 and 3: a team seat with no Fable left moves on Opus to the account that resets sooner than its own")
    func teamSeatMovesOnOpusToSoonest() throws {
        let (accounts, outcome) = try Self.fableLimit(["default": (0.30, 100), "1": (0.40, 12), "2": (0.20, 90)], fableOut: ["1", "2"], inPlace: Self.opus)
        guard case let .move(_, target) = outcome else {
            Issue.record("expected a move on Opus to account 1, got \(outcome)")
            return
        }
        #expect(target.id == "1")
        #expect(accounts.log.contains { $0.contains("to=1 model=\(Self.opus)") })
    }

    @Test("Rule 3: an account-wide limit moves the session to the soonest reset with room, not the emptiest")
    func accountLimitMovesToSoonest() throws {
        typealias F = ClaudeAccountFixtures
        let accounts = try TempAccounts(slots: 3)
        let clock = FakeClock(F.captureTime)
        try accounts.store.withState { state in
            for (id, used, days) in [("1", 0.05, 6.0), ("2", 0.88, 1.0), ("3", 0.50, 3.0)] {
                state.slots[id] = ClaudeAccountSlotState(reading: ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [
                    ClaudeUsageWindow(kind: "seven_day", utilization: used, resetsAt: F.captureTime + days * 86_400),
                ]), readAt: F.captureTime, probedAt: F.captureTime)
            }
        }
        let service = accounts.service(prober: TableProber(answers: [:]), clock: clock)
        let path = try accounts.write(lines: [F.transcriptRealLimit], name: "limit")
        let parking = ClaudeParkedSession(session: "s", from: "default", workspaceID: nil, surfaceID: nil, command: nil, at: F.captureTime)
        guard case let .move(_, target) = service.handleFailure(transcriptPath: path, session: "s", environment: [:], parking: parking) else {
            Issue.record("expected a move")
            return
        }
        #expect(target.id == "2")
    }

    // MARK: Wake

    @Test("Rule 2 at the wake: a parked Fable session with no Fable left anywhere wakes on Opus")
    func wakeFallsBackToOpus() {
        let engine = ClaudeAccountEngine()
        let pool = [ClaudeAccount(id: "3", directory: "/s/3"), ClaudeAccount(id: "4", directory: "/s/4")]
        var state = ClaudeAccountState()
        for (id, days) in [("3", 2.0), ("4", 5.0)] {
            var slot = ClaudeAccountSlotState(reading: ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [
                ClaudeUsageWindow(kind: "seven_day", utilization: 0.2, resetsAt: M.now + days * 86_400),
            ]), readAt: M.now)
            slot.modelOutUntil = ["fable": M.now + 6 * 86_400]
            state.slots[id] = slot
        }
        state.parked = [ClaudeParkedSession(session: "p", from: "3", workspaceID: "w", surfaceID: "s", command: "c", at: M.now - 600, model: "fable")]
        state.wakeAt = M.now - 1
        let (woken, _) = engine.wake(pool: pool, state: &state, now: M.now)
        #expect(woken.map(\.target.id) == ["3"])
        #expect(state.parked.isEmpty)
    }
}
