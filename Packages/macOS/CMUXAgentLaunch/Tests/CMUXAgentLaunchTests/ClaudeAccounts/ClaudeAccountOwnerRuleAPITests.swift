import CMUXAgentLaunch
import Foundation
import Testing

/// The owner's rule (6 Dec 2026) through the APIs the fix added: the Opus fallback of
/// ``ClaudeAccountPicker/choose(from:state:now:excluding:model:)``, the model of a move, the
/// Opus wake and the model-aware launch. Plus a read-only dry run on the live state file.
@Suite("ClaudeAccountOwnerRuleAPI")
struct ClaudeAccountOwnerRuleAPITests {
    typealias R = ClaudeAccountOwnerRuleTests
    typealias M = ClaudeAccountModelLimitTests

    @Test("Every case of the shared table: choose() keeps Fable where it is left, else falls back to Opus")
    func caseTableChoose() throws {
        let (now, ceiling, cases) = try R.table()
        var picker = ClaudeAccountPicker()
        picker.nearlyFull = ceiling
        for item in cases {
            let choice = picker.choose(from: item.pool, state: item.state, now: now, model: "fable")
            let expected = item.expect["chooseFable"] as? [String: Any]
            #expect(choice?.account.id == expected?["account"] as? String, "\(item.name): account")
            #expect(choice?.fallsBackToOpus == expected?["opus"] as? Bool, "\(item.name): Opus fallback")
        }
    }

    @Test("A move with no Fable left records Opus as the model the respawn runs on")
    func movedModelIsOpus() throws {
        let (accounts, outcome) = try R.fableLimit(["default": (0.30, 40), "1": (0.40, 12), "2": (0.20, 90)], fableOut: ["1", "2"], inPlace: nil)
        guard case let .move(recordID, _) = outcome else {
            Issue.record("expected a move, got \(outcome)")
            return
        }
        let service = accounts.service(prober: TableProber(answers: [:]), clock: FakeClock(M.now))
        #expect(service.movedModel(recordID: recordID) == ClaudeAccountPicker.opusModel)
    }

    @Test("A move to an account with Fable left keeps the session's model")
    func movedModelKept() throws {
        let (accounts, outcome) = try R.fableLimit(["default": (0.30, 20), "1": (0.40, 30), "2": (0.20, 90)], fableOut: ["1"], inPlace: R.opus)
        guard case let .move(recordID, _) = outcome else {
            Issue.record("expected a move, got \(outcome)")
            return
        }
        #expect(accounts.service(prober: TableProber(answers: [:]), clock: FakeClock(M.now)).movedModel(recordID: recordID) == nil)
    }

    @Test("The Opus wake is marked on the returned entry only, and a Fable wake is not")
    func wakeMarksOpus() {
        let engine = ClaudeAccountEngine()
        let pool = [ClaudeAccount(id: "3", directory: "/s/3"), ClaudeAccount(id: "4", directory: "/s/4")]
        var state = ClaudeAccountState()
        for (id, fableOut) in [("3", true), ("4", false)] {
            var slot = ClaudeAccountSlotState(reading: ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [
                ClaudeUsageWindow(kind: "seven_day", utilization: 0.2, resetsAt: M.now + 86_400),
            ]), readAt: M.now)
            if fableOut { slot.modelOutUntil = ["fable": M.now + 6 * 86_400] }
            state.slots[id] = slot
        }
        state.parked = [ClaudeParkedSession(session: "p", from: "3", workspaceID: "w", surfaceID: "s", command: "c", at: M.now - 600, model: "fable", opusCommand: "o")]
        state.wakeAt = M.now - 1
        var copy = state
        let (kept, _) = engine.wake(pool: pool, state: &copy, now: M.now)
        #expect(kept.map(\.target.id) == ["4"] && kept.first?.session.wokenOnOpus == nil)
        state.slots["4"]?.modelOutUntil = ["fable": M.now + 6 * 86_400]
        let (woken, _) = engine.wake(pool: pool, state: &state, now: M.now)
        #expect(woken.first?.session.wokenOnOpus == true && woken.first?.session.opusCommand == "o")
    }

    @Test("A parked Fable session is re-armed for Opus's release, not only Fable's")
    func fableParkWakesAtOpusRelease() {
        let engine = ClaudeAccountEngine()
        let pool = [ClaudeAccount(id: "3", directory: "/s/3")]
        var state = ClaudeAccountState()
        var slot = ClaudeAccountSlotState()
        slot.outUntil = M.now + 3_600
        slot.modelOutUntil = ["fable": M.now + 5 * 86_400]
        state.slots["3"] = slot
        state.parked = [ClaudeParkedSession(session: "p", from: "3", workspaceID: nil, surfaceID: nil, command: "c", at: M.now, model: "fable")]
        state.wakeAt = M.now - 1
        let (woken, _) = engine.wake(pool: pool, state: &state, now: M.now)
        #expect(woken.isEmpty && state.parked.count == 1)
        #expect(state.wakeAt == M.now + 3_600 + engine.wakeDelay)
    }

    // MARK: Launch

    /// Accounts default, 1, 2 with fresh readings and Fable marks, on a store at `M.now`.
    static func launchStore(fableOut: Set<String>) throws -> (TempAccounts, ClaudeAccountService) {
        let accounts = try TempAccounts(slots: 2)
        try accounts.store.withState { state in
            for (id, hours) in [("default", 10.0), ("1", 30.0), ("2", 90.0)] {
                var slot = ClaudeAccountSlotState(reading: ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [
                    ClaudeUsageWindow(kind: "seven_day", utilization: 0.3, resetsAt: M.now + hours * 3_600),
                ]), readAt: M.now, probedAt: M.now)
                if fableOut.contains(id) { slot.modelOutUntil = ["fable": M.now + 50 * 3_600] }
                state.slots[id] = slot
            }
        }
        return (accounts, accounts.service(prober: TableProber(answers: [:]), clock: FakeClock(M.now)))
    }

    @Test("A Fable launch kept on an account with Fable out is placed where Fable is left")
    func presetFableLaunchRepicks() throws {
        let (accounts, service) = try Self.launchStore(fableOut: ["default", "1"])
        let env = accounts.environment(on: .defaultLogin).merging([ClaudeAccountStore.chosenVariable: "default"]) { $1 }
        let choice = service.launchChoice(session: "s", environment: env, model: "fable")
        #expect(choice?.account.id == "2" && choice?.fallsBackToOpus == false)
        // An Opus launch keeps the account its launcher chose.
        #expect(service.launchChoice(session: "t", environment: env, model: "opus")?.account.id == "default")
    }

    @Test("A Fable launch with no Fable left anywhere goes to the soonest reset on Opus")
    func fableLaunchFallsBack() throws {
        let (_, service) = try Self.launchStore(fableOut: ["default", "1", "2"])
        let choice = service.launchChoice(session: "s", environment: [:], model: "fable")
        #expect(choice?.account.id == "default" && choice?.fallsBackToOpus == true)
    }

    @Test("The launch's --model value names its family: ids, aliases with a context suffix, none")
    func launchFamily() {
        #expect(ClaudeAccountService.launchFamily("claude-fable-5-2") == "fable")
        #expect(ClaudeAccountService.launchFamily("fable[1m]") == "fable")
        #expect(ClaudeAccountService.launchFamily("Opus") == "opus")
        #expect(ClaudeAccountService.launchFamily("claude-opus-5-5[1m]") == "opus")
        #expect(ClaudeAccountService.launchFamily("") == nil && ClaudeAccountService.launchFamily(nil) == nil)
    }

    // MARK: Live dry run (read only)

    /// Prints the rule's answers on the real account folder named by `VMUX_ROTATION_LIVE_DIR`;
    /// skipped without it. Reads `state.json` and `settings.json` only: no lock, no write.
    @Test("Live dry run on the real state file", .enabled(if: ProcessInfo.processInfo.environment["VMUX_ROTATION_LIVE_DIR"] != nil))
    func liveDryRun() throws {
        let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["VMUX_ROTATION_LIVE_DIR"]))
        let store = ClaudeAccountStore(root: root)
        let state = store.peekState()
        let pool = store.pool()
        let now = Date().timeIntervalSince1970
        let picker = ClaudeAccountPicker()
        let fable = picker.choose(from: pool, state: state, now: now, model: "fable")
        let line = "LIVE now=\(Int(now)) opus=\(picker.pick(from: pool, state: state, now: now)?.id ?? "none") fable=\(fable?.account.id ?? "none") fable-falls-back=\(fable?.fallsBackToOpus ?? false)"
        print(line)
        #expect(!pool.isEmpty)
    }
}
