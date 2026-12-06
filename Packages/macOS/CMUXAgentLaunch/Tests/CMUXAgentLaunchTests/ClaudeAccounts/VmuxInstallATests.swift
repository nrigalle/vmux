import CMUXAgentLaunch
import Foundation
import Testing

/// Vmux install A (16 Nov 2026): the behaviours agreed by the two leads at 14:58, one test
/// per behaviour. Times are seconds since 1970 on a fake clock.
@Suite("VmuxInstallA")
struct VmuxInstallATests {
    typealias M = ClaudeAccountModelLimitTests
    static let opus = "claude-opus-5-5"
    static let session = "5b736c13"

    /// Renders an ISO 8601 UTC time with milliseconds, as Claude writes it.
    static func stamp(_ seconds: Double) -> String {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.string(from: Date(timeIntervalSince1970: seconds))
    }

    /// A real reply line of `model` at `at`.
    static func reply(_ model: String, at: Double, id: String = UUID().uuidString) -> String {
        #"{"uuid":"\#(id)","timestamp":"\#(stamp(at))","type":"assistant","isSidechain":false,"message":{"model":"\#(model)"}}"#
    }

    /// A typed prompt line.
    static func prompt(_ text: String, at: Double) -> String {
        #"{"uuid":"\#(UUID().uuidString)","timestamp":"\#(stamp(at))","type":"user","isSidechain":false,"message":{"role":"user","content":"\#(text)"}}"#
    }

    /// The live Fable limit of 12 Nov on the default login, handled with or without item 3(b).
    /// For a team seat (`inPlace`) every other account is out of Fable too: under the owner's
    /// rule (6 Dec 2026) the switch in place happens only when no account has Fable left.
    static func fableCase(inPlace: String?, slots: Int = 3) throws -> (TempAccounts, ClaudeAccountService, FakeClock, String, ClaudeAccountService.FailureOutcome) {
        let accounts = try TempAccounts(slots: slots)
        if inPlace != nil { try markFableOut(accounts, slots: slots) }
        let clock = FakeClock(M.now)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let path = try accounts.write(lines: [M.fableReply, M.fableLimit], name: "fable")
        let parking = ClaudeParkedSession(session: session, from: "default", workspaceID: "w", surfaceID: "p", command: "c", at: M.now)
        let outcome = service.handleFailure(transcriptPath: path, session: session, environment: [:], parking: parking, inPlaceModel: inPlace)
        return (accounts, service, clock, path, outcome)
    }

    static let fableRecord = "35ac8ce9-0647-49e8-b3d9-d383f8dd67b1"

    /// Marks Fable out on the default login and slots 1...`slots` for a week from `M.now` (an
    /// older tool that parked a seat had marked its account already).
    static func markFableOut(_ accounts: TempAccounts, slots: Int) throws {
        try accounts.store.withState { state in
            for slot in ["default"] + (1...slots).map(String.init) { state.slots[slot, default: ClaudeAccountSlotState()].modelOutUntil = ["fable": M.now + 7 * 86_400] }
        }
    }

    // MARK: Item 3(b): Fable limit on an account with credit

    @Test("3(b): a team seat at a Fable limit, on an account with credit, switches to Opus in place: no park, no move")
    func fableLimitSwitchesInPlace() throws {
        let (accounts, _, _, _, outcome) = try Self.fableCase(inPlace: Self.opus)
        guard case let .switchModel(recordID, account, model) = outcome else {
            Issue.record("expected a switch in place, got \(outcome)")
            return
        }
        #expect(recordID == Self.fableRecord && account.id == "default" && model == Self.opus)
        let state = accounts.store.peekState()
        let decision = try #require(state.decisions[Self.fableRecord])
        #expect(decision.outcome == .moved && decision.from == "default" && decision.to == "default")
        #expect(decision.inPlaceModel == Self.opus && !decision.done)
        #expect(state.parked.isEmpty && state.placements[Self.session] == nil)
        // Fable is still out on that account: the mark is a fact, only the session's model changes.
        #expect(state.slots["default"]?.modelOutUntil?["fable"] != nil)
        #expect(accounts.log.contains { $0.contains("model-switch session=\(Self.session) slot=default from-model=fable to-model=\(Self.opus)") })
    }

    @Test("3(b) is for team seats only: without the in-place model the same limit still moves the session")
    func outsideTeamsNothingChanges() throws {
        let (_, _, _, _, outcome) = try Self.fableCase(inPlace: nil)
        guard case .move = outcome else {
            Issue.record("expected today's move, got \(outcome)")
            return
        }
    }

    @Test("3(b) never applies to an account-wide limit: the session moves as today")
    func accountWideLimitStillMoves() throws {
        typealias F = ClaudeAccountFixtures
        let accounts = try TempAccounts(slots: 3)
        let service = accounts.service(prober: ClaudeAccountMoveTests.realProbes, clock: FakeClock(F.captureTime))
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        let path = try accounts.write(lines: [F.transcriptUserPrompt, F.transcriptRealLimit], name: "real")
        let outcome = service.handleFailure(transcriptPath: path, session: "s", environment: accounts.environment(on: slot1), parking: ClaudeAccountMoveTests.parking(from: "1"), inPlaceModel: Self.opus)
        guard case .move = outcome else {
            Issue.record("expected a move, got \(outcome)")
            return
        }
    }

    @Test("3(b): an account with no room left (a full window) is not switched in place")
    func fullAccountIsNotSwitched() throws {
        let accounts = try TempAccounts(slots: 3)
        _ = try accounts.store.withState { state in
            state.slots["default"] = ClaudeAccountSlotState(reading: ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [
                ClaudeUsageWindow(kind: "seven_day", utilization: 0.97, resetsAt: M.now + 86_400),
            ]), readAt: M.now)
        }
        let clock = FakeClock(M.now)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let path = try accounts.write(lines: [M.fableReply, M.fableLimit], name: "fable")
        let parking = ClaudeParkedSession(session: Self.session, from: "default", workspaceID: "w", surfaceID: "p", command: "c", at: M.now)
        let outcome = service.handleFailure(transcriptPath: path, session: Self.session, environment: [:], parking: parking, inPlaceModel: Self.opus)
        if case .switchModel = outcome { Issue.record("a full account was switched in place") }
    }

    @Test("3(b): an Opus session at an Opus-only limit is not 'switched' to Opus")
    func sameFamilyIsNotSwitched() throws {
        let engine = ClaudeAccountEngine()
        var state = ClaudeAccountState()
        let failure = ClaudeTurnFailure.usageLimit(recordID: "r", resetsAt: M.now + 3_600, limitType: "seven_day_opus", at: M.now)
        #expect(engine.decideInPlace(failure, session: "s", on: .defaultLogin, failedFamily: "opus", targetModel: Self.opus, pool: [.defaultLogin], state: &state, now: M.now) == nil)
        #expect(state.decisions.isEmpty)
    }

    @Test("3(b): once the switch is done, neither tool copy acts on that limit record again")
    func doneSwitchIsNeverRedone() throws {
        let (accounts, service, clock, path, _) = try Self.fableCase(inPlace: Self.opus)
        service.finishModelSwitch(recordID: Self.fableRecord, error: nil)
        #expect(accounts.store.peekState().decisions[Self.fableRecord]?.done == true)
        clock.set(M.now + 3_600)
        // The transcript still ends on the limit until Opus replies: the done decision is what
        // keeps the watcher (any copy) from moving or parking the seat.
        #expect(service.pendingFailure(transcriptPath: path) == nil)
        let parking = ClaudeParkedSession(session: Self.session, from: "default", workspaceID: "w", surfaceID: "p", command: "c", at: clock.now)
        for inPlace in [nil, Self.opus] {
            let again = service.handleFailure(transcriptPath: path, session: Self.session, environment: [:], parking: parking, inPlaceModel: inPlace)
            guard case .alreadyDecided = again else {
                Issue.record("record acted on again (\(inPlace ?? "no in-place")): \(again)")
                continue
            }
        }
        #expect(accounts.store.peekState().parked.isEmpty)
    }

    @Test("3(b): a switch in flight is not taken over by the other copy before 300 s")
    func inFlightSwitchIsNotRetriedEarly() throws {
        let (_, service, clock, path, _) = try Self.fableCase(inPlace: Self.opus)
        clock.set(M.now + 61)
        #expect(service.pendingFailure(transcriptPath: path) == nil, "a move's 60 s in-flight life was used")
        clock.set(M.now + 301)
        #expect(service.pendingFailure(transcriptPath: path) != nil, "a lost switch must be tried again")
    }

    @Test("3(b): a switch skipped over a dialog is tried again after 5 min, 4 times at most, and never parks the seat")
    func skippedSwitchIsTriedAgain() throws {
        let (accounts, service, clock, path, _) = try Self.fableCase(inPlace: Self.opus)
        let parking = ClaudeParkedSession(session: Self.session, from: "default", workspaceID: "w", surfaceID: "p", command: "c", at: M.now)
        for attempt in 1...4 {
            service.finishModelSwitch(recordID: Self.fableRecord, error: "dialog open")
            #expect(accounts.store.peekState().decisions[Self.fableRecord]?.outcome == .failed)
            clock.set(clock.now + 61)
            #expect(service.pendingFailure(transcriptPath: path) == nil, "retried within a minute (try \(attempt))")
            clock.set(clock.now + 300)
            if attempt == 4 {
                #expect(service.pendingFailure(transcriptPath: path) == nil, "a fifth try")
                break
            }
            #expect(service.pendingFailure(transcriptPath: path) != nil, "not retried after 5 min (try \(attempt))")
            let again = service.handleFailure(transcriptPath: path, session: Self.session, environment: [:], parking: parking, inPlaceModel: Self.opus)
            guard case .switchModel = again else {
                Issue.record("try \(attempt + 1) was \(again)")
                return
            }
        }
        #expect(accounts.store.peekState().parked.isEmpty)
        #expect(accounts.log.contains { $0.contains("move-failed session=\(Self.session) reason=\"dialog open\"") })
    }

    @Test("3(b): a seat parked on Fable by the old tool is switched in place, and leaves the parked list")
    func parkedSeatIsSwitched() throws {
        let accounts = try TempAccounts(slots: 1)
        try Self.markFableOut(accounts, slots: 1)
        _ = try accounts.store.withState { state in
            state.decisions[Self.fableRecord] = ClaudeAccountDecision(outcome: .parked, session: Self.session, from: "default", to: nil, at: M.now - 3_600)
            state.parked = [ClaudeParkedSession(session: Self.session, from: "default", workspaceID: "w", surfaceID: "p", command: "c", at: M.now - 3_600, model: "fable")]
            state.wakeAt = M.now + 86_400
        }
        let clock = FakeClock(M.now)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let path = try accounts.write(lines: [M.fableReply, M.fableLimit], name: "fable")
        let parking = ClaudeParkedSession(session: Self.session, from: "default", workspaceID: "w", surfaceID: "p", command: "c", at: M.now)
        let outcome = service.handleFailure(transcriptPath: path, session: Self.session, environment: [:], parking: parking, inPlaceModel: Self.opus)
        guard case .switchModel = outcome else {
            Issue.record("expected a switch in place, got \(outcome)")
            return
        }
        let state = accounts.store.peekState()
        #expect(state.parked.isEmpty && state.wakeAt == nil)
    }

    @Test("3(b): for a team seat the watcher sees a parked Fable limit as pending; a parked weekly limit stays parked")
    func parkedTeamSeatIsPending() {
        let engine = ClaudeAccountEngine()
        var state = ClaudeAccountState()
        state.decisions[Self.fableRecord] = ClaudeAccountDecision(outcome: .parked, session: Self.session, from: "default", to: nil, at: M.now - 600)
        state.parked = [ClaudeParkedSession(session: Self.session, from: "default", workspaceID: "w", surfaceID: "p", command: "c", at: M.now - 600)]
        let fable = [M.fableReply, M.fableLimit]
        #expect(engine.pendingFailure(transcriptLines: fable, state: state, now: M.now) == nil, "outside a team the park holds")
        #expect(engine.pendingFailure(transcriptLines: fable, state: state, now: M.now, inPlaceModel: Self.opus) != nil)
        let weekly = ClaudeAccountFixtures.transcriptRealLimit
        state.decisions["b3af5b55-95a3-47c0-be52-b2931e47634c"] = ClaudeAccountDecision(outcome: .parked, session: Self.session, from: "1", to: nil, at: M.now - 600)
        #expect(engine.pendingFailure(transcriptLines: [weekly], state: state, now: M.now, inPlaceModel: Self.opus) == nil)
    }

    // MARK: Item 8: a live Fable reply ends a wrong Fable mark

    static func markedState(since: Double?) -> ClaudeAccountState {
        var slot = ClaudeAccountSlotState()
        slot.modelOutUntil = ["fable": M.now + 6 * 86_400]
        slot.modelOutSince = since.map { ["fable": $0] }
        return ClaudeAccountState(slots: ["1": slot])
    }

    @Test("8: a Fable mark now records when it was set")
    func markRecordsItsTime() throws {
        let (accounts, _, _, _, _) = try Self.fableCase(inPlace: nil)
        #expect(accounts.store.peekState().slots["default"]?.modelOutSince?["fable"] == M.now)
    }

    @Test("8: a Fable reply newer than the mark and than its process start ends the mark; anything older does not")
    func liveReplyClearsMark() {
        let engine = ClaudeAccountEngine()
        let account = ClaudeAccount(id: "1", directory: "/s/1")
        let since = M.now - 600
        let cases: [(reply: Double, start: Double, clears: Bool)] = [
            (M.now - 60, M.now - 3_600, true),
            (M.now - 900, M.now - 3_600, false),   // written before the mark
            (M.now - 60, M.now - 30, false),        // older than its own process: another account's reply (12:41:17)
        ]
        for item in cases {
            var state = Self.markedState(since: since)
            let events = engine.clearModelMark(account: account, reply: ClaudeReply(model: "claude-fable-5-2", at: item.reply), processStart: item.start, state: &state, now: M.now)
            #expect((state.slots["1"]?.modelOutUntil?["fable"] == nil) == item.clears, "reply \(item.reply - M.now) start \(item.start - M.now)")
            #expect(events.isEmpty != item.clears)
        }
        // An Opus reply says nothing about Fable.
        var state = Self.markedState(since: since)
        _ = engine.clearModelMark(account: account, reply: ClaudeReply(model: Self.opus, at: M.now - 60), processStart: M.now - 3_600, state: &state, now: M.now)
        #expect(state.slots["1"]?.modelOutUntil?["fable"] != nil)
    }

    @Test("8: an old mark with no set time is stamped first; only a reply after the stamp ends it")
    func oldMarkIsStampedThenCleared() throws {
        let accounts = try TempAccounts(slots: 1)
        _ = try accounts.store.withState { $0 = Self.markedState(since: nil) }
        let clock = FakeClock(M.now)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        let account = ClaudeAccount(id: "1", directory: accounts.root.appendingPathComponent("1").path)
        // A reply from before the stamp proves nothing: the mark may be newer than it.
        service.observeLiveReplies([.init(account: account, reply: ClaudeReply(model: "claude-fable-5-2", at: M.now - 60), processStart: M.now - 3_600)])
        #expect(accounts.store.peekState().slots["1"]?.modelOutSince?["fable"] == M.now)
        #expect(accounts.store.peekState().slots["1"]?.modelOutUntil?["fable"] != nil)
        clock.set(M.now + 200)
        service.observeLiveReplies([.init(account: account, reply: ClaudeReply(model: "claude-fable-5-2", at: M.now + 130), processStart: M.now - 3_600)])
        #expect(accounts.store.peekState().slots["1"]?.modelOutUntil?["fable"] == nil)
        #expect(accounts.log.contains { $0.contains("model-out-cleared slot=1 model=fable") })
    }

    // MARK: Item 7: a parked session that runs a turn again is dropped

    @Test("7: only a real prompt or reply after the park counts as a new turn")
    func ranTurnReadsRealRecords() {
        let parkedAt = M.now
        let hook = #"{"type":"system","subtype":"stop_hook_summary","timestamp":"\#(Self.stamp(parkedAt + 10))","isSidechain":false}"#
        let attachment = #"{"type":"attachment","timestamp":"\#(Self.stamp(parkedAt + 11))","isSidechain":false,"attachment":{"type":"hook_success"}}"#
        let localCommand = #"{"type":"user","timestamp":"\#(Self.stamp(parkedAt + 12))","isSidechain":false,"message":{"role":"user","content":"<local-command-stdout>Kept model as `Fable 5.2`</local-command-stdout>"}}"#
        let meta = #"{"type":"user","isMeta":true,"timestamp":"\#(Self.stamp(parkedAt + 13))","isSidechain":false,"message":{"role":"user","content":"<local-command-caveat>x</local-command-caveat>"}}"#
        let quiet = [M.fableReply, M.fableLimit, hook, attachment, localCommand, meta]
        #expect(!ClaudeTranscriptEvidence.ranTurn(after: parkedAt, transcriptLines: quiet))
        #expect(ClaudeTranscriptEvidence.ranTurn(after: parkedAt, transcriptLines: quiet + [Self.prompt("continue", at: parkedAt + 20)]))
        #expect(ClaudeTranscriptEvidence.ranTurn(after: parkedAt, transcriptLines: quiet + [Self.reply(Self.opus, at: parkedAt + 30)]))
        // A prompt from before the park is the turn that failed, not a new one.
        #expect(!ClaudeTranscriptEvidence.ranTurn(after: parkedAt, transcriptLines: [Self.prompt("go", at: parkedAt - 50)] + quiet))
    }

    @Test("7: dropping a parked entry closes its decision as a wake does, so the mover never decides it again")
    func dropClosesDecision() throws {
        let accounts = try TempAccounts(slots: 1)
        _ = try accounts.store.withState { state in
            state.decisions["r"] = ClaudeAccountDecision(outcome: .parked, session: "s", from: "1", to: nil, at: M.now - 7_200)
            state.parked = [ClaudeParkedSession(session: "s", from: "1", workspaceID: "w", surfaceID: "p", command: "c", at: M.now - 7_200, model: "fable")]
            state.wakeAt = M.now + 86_400
        }
        let clock = FakeClock(M.now)
        let service = accounts.service(prober: LyingProber(clock: clock), clock: clock)
        service.dropParkedSessions([(session: "s", account: .defaultLogin)])
        let state = accounts.store.peekState()
        #expect(state.parked.isEmpty && state.wakeAt == nil)
        let decision = try #require(state.decisions["r"])
        #expect(decision.outcome == .moved && decision.done && decision.to == "default")
        #expect(!ClaudeAccountEngine().mayRetry(decision, state: state, now: M.now + 86_400))
        #expect(accounts.log.contains { $0.contains("park-dropped session=s from=1 on=default") })
    }

    // MARK: Item 6 of the brief: the move message says jobs are gone

    @Test("6: the move message says background shells and monitors are gone, with no apostrophe")
    func movedMessageNamesLostJobs() {
        for text in [ClaudeAccountService.movedMessage, ClaudeAccountService.sameAccountMessage] {
            #expect(text.contains("Background shells and monitors") && text.contains("are gone"), "\(text)")
            #expect(!text.contains("'"), "an apostrophe breaks the quoted resume command")
        }
    }

    @Test("6: a parked command saved by the old tool still gets the same-account message at its wake")
    func legacyParkedCommandIsRewritten() {
        let old = "claude --resume s 'Your Claude account hit its usage limit; you are on another one now. Continue where you stopped.'"
        let rewritten = ClaudeAccountMoveCommand.resume(old, from: "1", to: ClaudeAccount(id: "1", directory: "/s/1"))
        #expect(rewritten.contains(ClaudeAccountService.sameAccountMessage))
        #expect(!rewritten.contains("you are on another one now"))
    }

    // MARK: Item 4: moves and resumes carry the current model

    static func resume(launch: [String], model: String?) -> String? {
        ClaudeAccountMoveCommand.resumeCommand(sessionID: "6fdd5a56-9455-4376-888b-f5e09774c0dc", executablePath: launch[0], launchArguments: launch,
                                               launcher: nil, permissionMode: nil, workingDirectory: "/w", environment: [:], model: model)
    }

    @Test("4: a seat launched on Fable and switched to Opus resumes on Opus, not on its launch model")
    func resumeCarriesCurrentModel() throws {
        for launch in [["claude", "--model", "claude-fable-5-2", "--effort", "high"], ["claude", "--model=claude-fable-5-2", "--effort", "high"]] {
            let command = try #require(Self.resume(launch: launch, model: Self.opus))
            #expect(command.contains("--model") && command.contains(Self.opus), "\(command)")
            #expect(!command.contains("claude-fable-5-2"), "the launch model came back: \(command)")
            #expect(command.contains("--effort") && command.contains("high"))
        }
        // A launch with no --model gets the current one; an unsafe value changes nothing.
        let added = try #require(Self.resume(launch: ["claude", "--effort", "high"], model: Self.opus))
        #expect(added.contains("--model") && added.contains(Self.opus))
        let kept = try #require(Self.resume(launch: ["claude", "--model", "claude-fable-5-2"], model: "x; rm -rf /"))
        #expect(kept.contains("claude-fable-5-2") && !kept.contains("rm -rf"))
    }

    @Test("4: the model of a session is its last real reply's, never an error record's")
    func lastReplyModel() {
        let lines = [Self.reply("claude-fable-5-2", at: M.now - 100), Self.reply(Self.opus, at: M.now - 50), M.fableLimit]
        #expect(ClaudeTranscriptEvidence.lastReply(transcriptLines: lines)?.model == Self.opus)
    }

    // MARK: Item 5: the drain skips sessions with background work

    @Test("5: stored lists decide; before the first stored Stop the two booleans decide")
    func drainBlocker() {
        typealias W = ClaudeBackgroundWork
        let running = W.Task(id: "b1", type: "monitor", status: "running", description: "watch build")
        let done = W.Task(id: "b2", type: "shell", status: "completed", description: nil)
        #expect(W.drainBlocker(tasks: [done, running], crons: [], hadPendingWork: false, hadCrons: false) != nil)
        #expect(W.drainBlocker(tasks: [done], crons: [W.Cron(id: "c", schedule: "*/5 * * * *")], hadPendingWork: false, hadCrons: false) != nil)
        #expect(W.drainBlocker(tasks: [done], crons: [], hadPendingWork: true, hadCrons: true) == nil, "fresh lists win over older flags")
        #expect(W.drainBlocker(tasks: nil, crons: nil, hadPendingWork: true, hadCrons: false) != nil)
        #expect(W.drainBlocker(tasks: nil, crons: nil, hadPendingWork: false, hadCrons: true) != nil)
        #expect(W.drainBlocker(tasks: nil, crons: nil, hadPendingWork: nil, hadCrons: nil) == nil)
    }

    @Test("5: the Stop payload's lists are kept bounded and without command text")
    func payloadListsAreBounded() throws {
        let payload: [String: Any] = [
            "background_tasks": (0..<40).map { ["id": "t\($0)", "type": "shell", "status": "running", "description": String(repeating: "d", count: 400), "command": "curl -H secret"] },
            "session_crons": [["id": "c1", "schedule": "*/10 * * * *", "prompt": "check"]],
        ]
        let tasks = try #require(ClaudeBackgroundWork.tasks(fromPayload: payload))
        #expect(tasks.count == ClaudeBackgroundWork.maximumEntries)
        #expect(tasks.allSatisfy { ($0.description?.count ?? 0) <= ClaudeBackgroundWork.maximumDescription })
        let encoded = String(decoding: try JSONEncoder().encode(tasks), as: UTF8.self)
        #expect(!encoded.contains("secret"))
        #expect(ClaudeBackgroundWork.crons(fromPayload: payload) == [ClaudeBackgroundWork.Cron(id: "c1", schedule: "*/10 * * * *")])
        #expect(ClaudeBackgroundWork.tasks(fromPayload: [:]) == nil)
    }

    // MARK: Item 9: verified submit

    @Test("9: the transcript proves a submit: a prompt holding the text, or the text queued")
    func submitEvidence() {
        let since = M.now
        let text = "From the lead: run the tests\nthen report"
        typealias E = ClaudeTranscriptEvidence
        #expect(E.submitEvidence(text: text, since: since, transcriptLines: [Self.prompt("From the lead: run the tests\\nthen report", at: since + 1)]) == .sent)
        let enqueue = #"{"type":"queue-operation","operation":"enqueue","timestamp":"\#(Self.stamp(since + 1))","content":"From the lead: run the tests\nthen report"}"#
        #expect(E.submitEvidence(text: text, since: since, transcriptLines: [enqueue]) == .queued)
        let attachment = #"{"type":"attachment","timestamp":"\#(Self.stamp(since + 1))","isSidechain":false,"attachment":{"type":"queued_command","prompt":"From the lead: run the tests then report"}}"#
        #expect(E.submitEvidence(text: text, since: since, transcriptLines: [attachment]) == .queued)
        // A prompt that lost its middle is not proof.
        #expect(E.submitEvidence(text: text, since: since, transcriptLines: [Self.prompt("From the lead: report", at: since + 1)]) == .differs)
        // A trailing backslash (line continuation) is not part of the sent prompt (seen live).
        #expect(E.submitEvidence(text: "Reply OK. probe-retry-1 \\", since: since, transcriptLines: [Self.prompt("Reply OK. probe-retry-1", at: since + 1)]) == .sent)
        // The same text sent long before is not this send.
        #expect(E.submitEvidence(text: text, since: since, transcriptLines: [Self.prompt("From the lead: run the tests then report", at: since - 60)]) == ClaudeSubmitEvidence.none)
    }

    @Test("3(b): the switch is confirmed by 'Set model to' naming Opus, then by the first reply on Opus")
    func modelSwitchConfirmation() {
        let since = M.now
        let set = #"{"type":"user","timestamp":"\#(Self.stamp(since + 3))","isSidechain":false,"message":{"role":"user","content":"<local-command-stdout>Set model to `Opus 5.5` and saved as your default for new sessions</local-command-stdout>"}}"#
        let kept = #"{"type":"user","timestamp":"\#(Self.stamp(since + 3))","isSidechain":false,"message":{"role":"user","content":"<local-command-stdout>Kept model as `Fable 5.2`</local-command-stdout>"}}"#
        typealias E = ClaudeTranscriptEvidence
        #expect(E.modelSwitchConfirmed(to: "opus", after: since, transcriptLines: [set]))
        #expect(!E.modelSwitchConfirmed(to: "opus", after: since, transcriptLines: [kept]))
        #expect(!E.modelSwitchConfirmed(to: "opus", after: since + 60, transcriptLines: [set]))
        let lines = [Self.reply("claude-fable-5-2", at: since - 10), set, Self.reply(Self.opus, at: since + 20)]
        #expect(E.firstReply(after: since, transcriptLines: lines)?.model == Self.opus)
    }

    // MARK: Item 1: teams

    static func teamStore() -> VmuxTeamStore {
        VmuxTeamStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("vmux-teams-\(UUID().uuidString)"))
    }

    static func team(lead: String = "AB165197-0000-4000-8000-000000000001", workspace: String = "2784FCB3-5523-44D8-B105-7A122ED422B0") -> VmuxTeam {
        VmuxTeam(name: "Scratch team", leadStableSurfaceID: lead, leadSurfaceID: "11FD72A4-0000-4000-8000-000000000001", workspaceID: workspace, planPath: "/tmp/plan.md", startedAt: M.now)
    }

    @Test("1: the pane that starts a team is its lead; every other pane of the workspace is a seat; stop ends it")
    func teamRoles() throws {
        let store = Self.teamStore()
        try store.start(Self.team())
        let lead = try #require(store.role(workspaceID: "2784fcb3-5523-44d8-b105-7a122ed422b0", stableSurfaceID: "AB165197-0000-4000-8000-000000000001"))
        #expect(lead.role == .lead && lead.team.switchesToOpusOnFableLimit)
        #expect(store.role(workspaceID: "2784FCB3-5523-44D8-B105-7A122ED422B0", stableSurfaceID: "OTHER")?.role == .seat)
        #expect(store.role(workspaceID: "072962F2-152C-48A7-92D2-DF9EAA181C57", stableSurfaceID: "OTHER") == nil, "another workspace is not in the team")
        // A second lead in the same workspace is refused; the same lead may start again.
        #expect(throws: VmuxTeamError.self) { try store.start(Self.team(lead: "CD000000-0000-4000-8000-000000000002")) }
        try store.start(Self.team())
        #expect(try store.stop(workspaceID: "2784FCB3-5523-44D8-B105-7A122ED422B0", now: M.now + 60)?.stoppedAt == M.now + 60)
        #expect(store.role(workspaceID: "2784FCB3-5523-44D8-B105-7A122ED422B0", stableSurfaceID: "OTHER") == nil)
        // Kept as history, with no `.json` left for the wrapper's check at each launch.
        #expect(store.history().count == 1 && store.allTeams().isEmpty)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: store.root.path)) ?? []
        #expect(!names.contains { $0.hasSuffix(".json") })
    }

    @Test("1: after a Vmux restart the lead's new runtime ids are recorded under the same key")
    func teamRefresh() throws {
        let store = Self.teamStore()
        try store.start(Self.team())
        #expect(store.refresh(leadStableSurfaceID: "ab165197-0000-4000-8000-000000000001", workspaceID: "NEW-WS", leadSurfaceID: "NEW-PANE"))
        #expect(store.team(workspaceID: "NEW-WS")?.leadSurfaceID == "NEW-PANE")
        #expect(store.team(workspaceID: "2784FCB3-5523-44D8-B105-7A122ED422B0") == nil)
        #expect(!store.refresh(leadStableSurfaceID: "ab165197-0000-4000-8000-000000000001", workspaceID: "NEW-WS", leadSurfaceID: "NEW-PANE"))
    }

    @Test("6: the team name becomes one plain brain label, added once to existing labels")
    func brainLabel() {
        #expect(VmuxTeamStore.plainLabel("Atlas team (plain)") == "Atlas team plain")
        #expect(VmuxTeamStore.plainLabel("Improve VMUX") == "Improve VMUX")
        #expect(VmuxTeamStore.plainLabel("(((") == nil)
        #expect(VmuxTeamStore.mergedLabels(existing: nil, adding: "Atlas team") == "Atlas team")
        #expect(VmuxTeamStore.mergedLabels(existing: "a, Atlas team", adding: "Atlas team") == "a,Atlas team")
        #expect(VmuxTeamStore.mergedLabels(existing: "a", adding: "b") == "a,b")
    }

    // MARK: Item 10: a flag is never a session id

    @Test("10: pick drops a session value that is a flag (switch.log 16 Nov 14:17:33)")
    func flagIsNotASession() {
        #expect(ClaudeAccountService.launchSessionArgument("--dangerously-skip-permissions") == nil)
        #expect(ClaudeAccountService.launchSessionArgument("") == nil)
        #expect(ClaudeAccountService.launchSessionArgument("0ad53877-0000-4000-8000-000000000000") == "0ad53877-0000-4000-8000-000000000000")
    }

    // MARK: Item 11: state stays readable

    @Test("11: the store writes every new key (copied to $VMUX_INSTALL_A_STATE_OUT for the old-binary check)")
    func writesNewFormatState() throws {
        let accounts = try TempAccounts(slots: 4)
        _ = try accounts.store.withState { state in
            var slot = ClaudeAccountSlotState(outUntil: M.now + 3_600)
            slot.outSince = M.now
            slot.modelOutUntil = ["fable": M.now + 86_400]
            slot.modelOutSince = ["fable": M.now]
            state.slots["1"] = slot
            state.decisions["r-in-place"] = ClaudeAccountDecision(outcome: .moved, session: "s1", from: "1", to: "1", at: M.now, done: true, attempts: 1, inPlaceModel: Self.opus)
            state.decisions["r-parked"] = ClaudeAccountDecision(outcome: .parked, session: "s2", from: "2", to: nil, at: M.now)
            state.parked = [ClaudeParkedSession(session: "s2", from: "2", workspaceID: "w", surfaceID: "p", command: "c", at: M.now, model: "fable")]
            state.wakeAt = M.now + 3_600
        }
        let data = try Data(contentsOf: accounts.root.appendingPathComponent("state.json"))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"inPlaceModel\"") && text.contains("\"modelOutSince\""))
        if let out = ProcessInfo.processInfo.environment["VMUX_INSTALL_A_STATE_OUT"], !out.isEmpty {
            try data.write(to: URL(fileURLWithPath: out))
        }
    }

    @Test("11: a decision switched in place is stored as an ordinary move, with only optional new keys")
    func stateStaysCompatible() throws {
        let decision = ClaudeAccountDecision(outcome: .moved, session: "s", from: "1", to: "1", at: M.now, done: true, attempts: 1, inPlaceModel: Self.opus)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(decision)) as? [String: Any])
        #expect(object["outcome"] as? String == "moved")
        // A file written before 16 Nov (no new key) still reads.
        let old = #"{"outcome":"parked","session":"s","from":"1","at":1,"done":false,"acknowledged":false}"#
        #expect(try JSONDecoder().decode(ClaudeAccountDecision.self, from: Data(old.utf8)).inPlaceModel == nil)
        let oldSlot = #"{"placedSinceRead":0,"modelOutUntil":{"fable":2}}"#
        #expect(try JSONDecoder().decode(ClaudeAccountSlotState.self, from: Data(oldSlot.utf8)).modelOutSince == nil)
    }
}
