import Foundation

// Vmux Claude account switch, part 5 of 5: the operations the wrapper, the CLI mover and the
// app call. Each one logs every event and returns plain values; nothing here touches a pane.
//
// Locking (review round 1, P1-2): the state lock is held only for in-memory work. A probe
// runs in three phases: claim the stale accounts under the lock (their `probedAt` is set, so
// no other process probes them), probe with the lock released, store the results under the
// lock again. A launch never probes: it picks from cached readings and the CLI starts a
// detached refresh when readings are stale. A failed probe counts as an attempt, so it is not
// repeated before `freshFor`.
//
// Who calls what:
// - wrapper launch: `cmux claude-account pick` -> ``accountForLaunch(session:environment:)``,
//   then (detached) `cmux claude-account refresh` -> ``refreshStaleAccounts()``
// - StopFailure hook, detached: `cmux claude-account move` -> ``handleFailure(...)``, then the
//   CLI respawns the pane and reports with ``finishMove(recordID:error:)``
// - app, every limit look: ``teamVerdict(recordID:transcriptPath:)``, ``wakeIfDue()``

/// Runs the switch's operations against one store.
public struct ClaudeAccountService: Sendable {
    public let store: ClaudeAccountStore
    public let prober: any ClaudeAccountProbing
    public var engine = ClaudeAccountEngine()
    /// Current time, seconds since 1970; replaced by a fake clock in tests.
    public var clock: @Sendable () -> Double = { Date().timeIntervalSince1970 }
    /// How long the app waits for the mover's decision before pausing as today, seconds.
    public var decisionWait: Double = 60
    /// Longest wait for the state lock in a launch, seconds; then the launch is left as today.
    public var launchLockWait: Double = 1

    /// The text the moved session receives as its first prompt. A move restarts the Claude
    /// process, so it says, as ``drainedMessage`` does, that background jobs are gone (install
    /// A, 16 Nov 2026). No apostrophe: it sits inside a quoted command.
    public static let movedMessage = "Your Claude account hit its usage limit; you are on another one now. Background shells and monitors started before the move are gone: restart the ones you still need, then continue where you stopped."

    /// The first prompt of a session started again on the account it already had (a wake
    /// after that account's reset). No apostrophe: it replaces ``movedMessage`` inside a
    /// quoted command (``ClaudeAccountMoveCommand/resume(_:from:to:)``).
    public static let sameAccountMessage = "Your Claude account can be used again; you are still on the same one. Background shells and monitors started before the restart are gone: restart the ones you still need, then continue where you stopped."

    /// The ``movedMessage`` of tools built before 16 Nov 2026, still inside resume commands
    /// saved with parked sessions; ``ClaudeAccountMoveCommand/resume(_:from:to:)`` replaces it too.
    public static let legacyMovedMessages = ["Your Claude account hit its usage limit; you are on another one now. Continue where you stopped."]

    /// The prompt typed after `/model` in a switch in place (item 3(b)): `/model` alone starts
    /// no turn (seen 15 Nov 2026, seat ed4d24d5).
    public static func modelSwitchMessage(model: String) -> String {
        "Vmux switched this session to \(model): the Fable limit was reached on this account, which still has credit for other models. Continue where you stopped."
    }

    /// A service over `store`, probing with `prober`.
    public init(store: ClaudeAccountStore, prober: any ClaudeAccountProbing) {
        self.store = store
        self.prober = prober
    }

    // MARK: Launch

    /// The session id the wrapper gave `pick`, or nil. A value that starts with `-` is a flag
    /// the wrapper read as an id (16 Nov 2026, 14:17:33: `claude --resume
    /// --dangerously-skip-permissions` logged `launch-keep session=--dangerously-skip-permissions`).
    public static func launchSessionArgument(_ value: String?) -> String? {
        guard let value, !value.isEmpty, !value.hasPrefix("-") else { return nil }
        return value
    }

    /// The account a new Claude launch should use, or nil to change nothing (switch off, no
    /// slot folders, all out, another kind of login, a slot outside the pool, a busy lock).
    /// Never probes. A launch that already chose an account (a restore, a move) keeps it and
    /// is counted once (amendment C), unless that account is out and another is usable: then
    /// it is moved before its first turn.
    public func accountForLaunch(session: String?, environment: [String: String]) -> ClaudeAccount? {
        launchChoice(session: session, environment: environment)?.account
    }

    /// ``accountForLaunch(session:environment:)`` for a launch of model family `model`
    /// (`fable`; nil when unknown), by the owner's rule: a kept account that cannot take that
    /// model is replaced by the rule's choice, and a Fable launch with no Fable left anywhere
    /// gets ``ClaudeAccountChoice/fallsBackToOpus`` (the wrapper then launches Opus).
    public func launchChoice(session: String?, environment: [String: String], model: String? = nil) -> ClaudeAccountChoice? {
        let pool = store.pool()
        guard !pool.isEmpty, !ClaudeAccountStore.isOtherLogin(environment) else { return nil }
        let preset = environment[ClaudeAccountStore.slotVariable].map { !$0.isEmpty } == true
            || environment[ClaudeAccountStore.chosenVariable] == "default"
        let presetAccount = preset ? store.account(in: environment, pool: pool) : nil
        if preset, presetAccount == nil { return nil }
        let now = clock()
        let result = try? store.withState(wait: launchLockWait) { state -> (ClaudeAccountChoice?, [ClaudeAccountEvent]) in
            if let kept = presetAccount {
                // The launcher chose this account: it stays while it can take this model.
                let slot = state.slots[kept.id] ?? ClaudeAccountSlotState()
                let other = engine.picker.isEligible(slot, now: now, model: model) ? nil : engine.picker.choose(from: pool, state: state, now: now, model: model)
                let choice = other ?? ClaudeAccountChoice(account: kept, fallsBackToOpus: false)
                engine.note(session: session, on: choice.account, state: &state)
                let kind = other == nil ? "launch-keep" : "launch-repick"
                let switched = choice.fallsBackToOpus ? [("model", ClaudeAccountPicker.opusModel)] : []
                return (choice, [ClaudeAccountEvent(kind, [("session", session ?? "-"), ("slot", choice.account.id)] + (other == nil ? [] : [("was", kept.id)]) + switched)])
            }
            return engine.placeLaunch(session: session, pool: pool, state: &state, now: now, model: model)
        }
        guard let result else {
            store.log([ClaudeAccountEvent("launch-none", [("session", session ?? "-"), ("reason", "state lock busy")])])
            return nil
        }
        store.log(result.1)
        return result.0
    }

    /// The model family of a launch's `--model` value: `claude-fable-5-2` and `fable[1m]` give
    /// `fable`, `opus` gives `opus`; nil for none or a value that names no family.
    public static func launchFamily(_ model: String?) -> String? {
        guard let model = model?.lowercased(), !model.isEmpty else { return nil }
        if model.hasPrefix("claude-") { return ClaudeTranscriptEvidence.family(of: model) }
        let word = model.prefix { $0.isLetter }
        return word.isEmpty ? nil : String(word)
    }

    /// The model a decided move switches its session to (the owner's rule 2: Fable gone
    /// everywhere, so Opus), or nil to keep the session's model.
    public func movedModel(recordID: String) -> String? {
        store.peekState().decisions[recordID]?.model
    }

    /// Whether some account's reading is stale (the CLI then starts a detached refresh).
    public func hasStaleAccounts() -> Bool {
        let pool = store.pool()
        return !pool.isEmpty && !engine.staleAccounts(in: pool, state: store.peekState(), now: clock()).isEmpty
    }

    /// Probes every stale account once, outside the lock (detached from launches).
    public func refreshStaleAccounts() {
        let pool = store.pool()
        guard !pool.isEmpty else { return }
        store.log(probe { engine.staleAccounts(in: pool, state: $0, now: $1) })
    }

    // MARK: Failure

    /// What the mover does after a failed turn.
    public enum FailureOutcome: Equatable, Sendable {
        /// Nothing: switch off, not a real limit (amendment A), an old record, or an account
        /// outside the pool.
        case ignored(String)
        /// Respawn the session on this account, then call ``finishMove(recordID:error:)``.
        case move(recordID: String, to: ClaudeAccount)
        /// Every account is out; the session waits until `wakeAt`.
        case parked(recordID: String, wakeAt: Double?, slot: String?)
        /// This failure was decided before (the hook ran twice).
        case alreadyDecided(ClaudeAccountDecision)
        /// Item 3(b): keep the session on `account` and switch it to `model` in place, then call
        /// ``finishModelSwitch(recordID:error:)``.
        case switchModel(recordID: String, account: ClaudeAccount, model: String)
    }

    /// Reads the transcript's last failure; on a real limit or dead login, marks the account
    /// out first (invariant B, saved before any probe), probes stale accounts outside the
    /// lock, then moves or parks the session.
    /// - Parameters:
    ///   - environment: The failed process's own environment, which names its account
    ///     (``ClaudeAccountStore/failedProcessEnvironment(captured:event:)``); nil when it is
    ///     not known, and then nothing is marked or moved.
    ///   - parking: How the session is started again if it has to wait.
    ///   - inPlaceModel: For a team seat with item 3(b) on, the model a model-only limit
    ///     switches it to in place (``ClaudeAccountEngine/decideInPlace``); nil keeps the
    ///     move-or-park path for every failure.
    ///   - processStart: When the process that runs the session now started (seconds since
    ///     1970); a failure record written before it belongs to an earlier process, maybe on
    ///     another account, and is never charged to this one (6 Dec 2026, 14:33:27Z: a weekly
    ///     limit hit on `default` at 14:32:09 was charged to slot 1, where the seat had been
    ///     relaunched at 14:33:18). Nil skips the check.
    ///   - launchModel: The model the session was launched with (`--model`); a session launched
    ///     on Fable that now runs Opus goes back to Fable when an account has Fable left (the
    ///     owner's rule 1). Nil keeps the session's current model as its wish.
    public func handleFailure(transcriptPath: String, session: String, environment: [String: String]?, parking: ClaudeParkedSession, inPlaceModel: String? = nil, processStart: Double? = nil, launchModel: String? = nil) -> FailureOutcome {
        let pool = store.pool()
        guard !pool.isEmpty else { return .ignored("switch off or no slot folders") }
        let lines = ClaudeUsageReader.tailLines(ofFileAt: transcriptPath)
        guard let failure = ClaudeUsageReader.lastFailure(transcriptLines: lines) else {
            return .ignored("no failed turn at the end of the transcript")
        }
        // The session's model, for a model-only limit (live run 2: a Fable limit with Opus
        // still usable on that login).
        // A session with no real reply yet has no model: the limit message names it.
        let model = ClaudeUsageReader.lastModelFamily(transcriptLines: lines) ?? ClaudeUsageReader.limitModelFamily(transcriptLines: lines)
        guard let environment else {
            store.log([ClaudeAccountEvent("ignored", [("session", session), ("reason", "account of the failed process unknown")])])
            return .ignored("account unknown")
        }
        guard let from = store.account(in: environment, pool: pool) else {
            store.log([ClaudeAccountEvent("ignored", [("session", session), ("reason", "account outside the pool")])])
            return .ignored("account outside the pool")
        }
        let now = clock()
        if store.peekState().decisions[failure.recordID] == nil, !engine.isCurrent(failure, now: now) {
            store.log([ClaudeAccountEvent("ignored", [("session", session), ("reason", "old record"), ("record", failure.recordID)])])
            return .ignored("old record")
        }
        if store.peekState().decisions[failure.recordID] == nil, engine.predatesProcess(failure, processStart: processStart) {
            store.log([ClaudeAccountEvent("ignored", [("session", session), ("slot", from.id), ("reason", "record written before the running process started"), ("record", failure.recordID)])])
            return .ignored("record older than the process")
        }
        // The owner's rule 1: a session launched on Fable wants Fable back wherever it is left.
        let launchFamily = Self.launchFamily(launchModel)
        let preferred = launchFamily == ClaudeAccountPicker.fableFamily && model != launchFamily ? launchModel.map { (family: ClaudeAccountPicker.fableFamily, model: $0) } : nil
        // Phase 1: mark out first and save it, before anything that can fail or take time.
        let marked = try? store.withState { state -> (FailureOutcome?, [ClaudeAccountEvent]) in
            // A refused or lost move is decided again, a bounded number of times; the account
            // was marked out at the first try (`markFailed` changes nothing for a known record).
            if let known = state.decisions[failure.recordID] {
                let open = inPlaceModel == nil ? engine.mayRetry(known, state: state, now: now) : engine.mayDecideInPlace(known, state: state, now: now)
                if !open { return (.alreadyDecided(known), []) }
            }
            var events = engine.markFailed(failure, on: from, state: &state, now: now, model: model).map { Self.tagged($0, session: session) }
            if case .other = failure { return (.ignored("not a usage limit"), events) }
            // Item 3(b): no probe is needed, the limit record itself says the account is not
            // wholly out; the cached state says whether it still has room.
            if let inPlaceModel, let (_, switched) = engine.decideInPlace(failure, session: session, on: from, failedFamily: model, targetModel: inPlaceModel, pool: pool, state: &state, now: now) {
                events += switched
                return (.switchModel(recordID: failure.recordID, account: from, model: inPlaceModel), events)
            }
            return (nil, events)
        }
        guard let marked else { return .ignored("state unavailable") }
        store.log(marked.1)
        if let early = marked.0 { return early }
        // Phase 2: probe the other stale accounts with the lock released.
        store.log(probe { engine.staleAccounts(in: pool, state: $0, now: $1, excluding: [from.id]) })
        // Phase 3: decide on the state as it is now.
        let decided = try? store.withState { state -> (FailureOutcome, [ClaudeAccountEvent]) in
            // Checked again under the lock: of two movers retrying at once, one wins.
            if let known = state.decisions[failure.recordID], !engine.mayRetry(known, state: state, now: clock()) { return (.alreadyDecided(known), []) }
            let (decision, target, events) = engine.decide(failure, session: session, from: from, pool: pool, parking: parking, state: &state, now: clock(), model: model, preferred: preferred)
            if let target { return (.move(recordID: failure.recordID, to: target), events) }
            let next = engine.picker.earliestRelease(from: pool, state: state, now: clock())
            return (decision.outcome == .parked ? .parked(recordID: failure.recordID, wakeAt: state.wakeAt, slot: next?.account.id) : .alreadyDecided(decision), events)
        }
        guard let decided else { return .ignored("state unavailable") }
        store.log(decided.1)
        return decided.0
    }

    /// Reports how a switch in place went (item 3(b)): done, so neither tool copy acts on that
    /// limit record again; or not done (a dialog or a draft in the prompt, nothing typed; or
    /// `/model` and the resume both failed), so it is tried again after
    /// ``ClaudeAccountEngine/inPlaceRetryDelay``, ``ClaudeAccountEngine/maximumAttempts`` times
    /// at most. The seat is never parked meanwhile.
    public func finishModelSwitch(recordID: String, error: String?) {
        finishMove(recordID: recordID, error: error)
    }

    /// One live session's last reply, for ``observeLiveReplies(_:)``.
    public struct LiveReply: Sendable {
        public var account: ClaudeAccount
        public var reply: ClaudeReply
        /// The session's Claude process start, seconds since 1970.
        public var processStart: Double
        /// The session's transcript ends on an API error: its reply proves nothing.
        public var endsOnFailure: Bool

        /// Creates an observation from explicit values.
        public init(account: ClaudeAccount, reply: ClaudeReply, processStart: Double, endsOnFailure: Bool = false) {
            self.account = account
            self.reply = reply
            self.processStart = processStart
            self.endsOnFailure = endsOnFailure
        }
    }

    /// Item 8, at every watcher scan: gives older model marks a set time, then ends each model
    /// mark a live reply proves wrong (``ClaudeAccountEngine/clearModelMark``). Takes the lock
    /// only when a mark has no set time or some reply could end one.
    public func observeLiveReplies(_ replies: [LiveReply]) {
        let now = clock()
        let peek = store.peekState()
        let unstamped = peek.slots.values.contains { slot in (slot.modelOutUntil ?? [:]).contains { now < $0.value && slot.modelOutSince?[$0.key] == nil } }
        let candidate = replies.contains { live in
            guard let family = live.reply.family, let until = peek.slots[live.account.id]?.modelOutUntil?[family] else { return false }
            return now < until
        }
        guard unstamped || candidate else { return }
        let events = (try? store.withState { state -> [ClaudeAccountEvent] in
            _ = engine.stampModelMarks(state: &state, now: now)
            return replies.flatMap { engine.clearModelMark(account: $0.account, reply: $0.reply, processStart: $0.processStart, endsOnFailure: $0.endsOnFailure, state: &state, now: now) }
        }) ?? []
        store.log(events)
    }

    /// Item 7, at every watcher scan: drops each parked session that ran a turn again, with
    /// the account it runs on now (else nil: the one it was parked from).
    /// - Parameter ran: Sessions found running again, with their current account.
    public func dropParkedSessions(_ ran: [(session: String, account: ClaudeAccount?)]) {
        guard !ran.isEmpty else { return }
        let events = (try? store.withState { state -> [ClaudeAccountEvent] in
            ran.flatMap { entry -> [ClaudeAccountEvent] in
                guard let parked = state.parked.first(where: { $0.session == entry.session }) else { return [] }
                let account = entry.account ?? ClaudeAccount(id: parked.from, directory: store.pool().first { $0.id == parked.from }?.directory)
                return engine.dropParked(session: entry.session, on: account, state: &state)
            }
        }) ?? []
        store.log(events)
    }

    /// Reports how a decided move went: done, or failed so the app pauses as today.
    public func finishMove(recordID: String, error: String?) {
        let events = (try? store.withState { state -> [ClaudeAccountEvent] in
            if let error { return engine.markMoveFailed(recordID: recordID, reason: error, state: &state) }
            state.decisions[recordID]?.done = true
            return []
        }) ?? []
        store.log(events)
    }

    // MARK: Drain (move ahead of a limit)

    /// The text a session receives when it is moved before its account runs out.
    public static let drainedMessage = "Vmux moved this session to another Claude account before the old one ran out; nothing failed. Background shells and monitors started before the move are gone: restart the ones you still need, then continue where you stopped."

    /// Decides whether a resting session leaves its account now, and records it. The caller
    /// has already checked that the session's turn is over and its transcript quiet.
    /// - Parameters:
    ///   - environment: The session's launch capture, which names its account; nil = unknown.
    ///   - model: The session's model family, so a model-only limit on the target is avoided.
    /// - Returns: The accounts to move between, or nil to leave the session where it is.
    public func drainIfDue(session: String, environment: [String: String]?, model: String?) -> (from: ClaudeAccount, to: ClaudeAccount)? {
        let pool = store.pool()
        guard pool.count > 1, let environment, let from = store.account(in: environment, pool: pool) else { return nil }
        let now = clock()
        // Cheap look without the lock first: almost every scan ends here.
        guard engine.drainTarget(session: session, from: from, pool: pool, state: store.peekState(), now: now, model: model) != nil else { return nil }
        let result = try? store.withState { state -> (ClaudeAccount?, [ClaudeAccountEvent]) in
            guard let target = engine.drainTarget(session: session, from: from, pool: pool, state: state, now: now, model: model) else { return (nil, []) }
            return (target, engine.markDrained(session: session, from: from, to: target, state: &state, now: now))
        }
        store.log(result?.1 ?? [])
        return result?.0.map { (from: from, to: $0) }
    }

    /// Whether ``drainIfDue(session:environment:model:)`` would move the session now; reads the
    /// state without the lock and records nothing (for the log of a skipped drain).
    public func drainWouldMove(session: String, environment: [String: String]?, model: String?) -> Bool {
        let pool = store.pool()
        guard pool.count > 1, let environment, let from = store.account(in: environment, pool: pool) else { return false }
        return engine.drainTarget(session: session, from: from, pool: pool, state: store.peekState(), now: clock(), model: model) != nil
    }

    /// Records a drain a person asked for: any eligible account of the pool may be the
    /// target (the thresholds of ``drainIfDue(session:environment:model:)`` do not apply).
    /// Returns false, and records nothing, when the target cannot take a session now.
    public func drainByHand(session: String, from: ClaudeAccount, to target: ClaudeAccount, model: String?) -> Bool {
        let now = clock()
        let events = try? store.withState { state -> [ClaudeAccountEvent]? in
            guard engine.picker.isEligible(state.slots[target.id] ?? ClaudeAccountSlotState(), now: now, model: model) else { return nil }
            return engine.markDrained(session: session, from: from, to: target, state: &state, now: now)
        }
        // `try?` flattens the two optionals: nil is a busy lock or a refused target.
        guard let events else { return false }
        store.log(events.map { ClaudeAccountEvent($0.kind, $0.fields + [("by", "hand")]) })
        return true
    }

    /// Reports a drain that could not be carried out. The session stays on its account and
    /// may be tried again after 5 minutes (not at every scan).
    public func drainFailed(session: String, reason: String) {
        let now = clock()
        _ = try? store.withState { state in state.drains?[session] = now - engine.drainRest + 300 }
        store.log([ClaudeAccountEvent("drain-failed", [("session", session), ("reason", reason)])])
    }

    // MARK: Watcher

    /// The failure of a session's transcript that the mover must be given now, or nil: no
    /// real limit or dead login at its end, an old record, or one already decided for good.
    /// Reads files only; the watcher calls it for every live session at every scan.
    /// - Parameter inPlaceModel: For a team seat with item 3(b) on, the model it switches to:
    ///   a model-only limit it was parked for is pending too, when the switch can happen
    ///   (``ClaudeAccountEngine/pendingFailure``).
    public func pendingFailure(transcriptPath: String, inPlaceModel: String? = nil) -> ClaudeTurnFailure? {
        let lines = ClaudeUsageReader.tailLines(ofFileAt: transcriptPath)
        return engine.pendingFailure(transcriptLines: lines, state: store.peekState(), now: clock(), inPlaceModel: inPlaceModel)
    }

    /// Reports how the wake's respawn of one parked session went. Done: its parked decision
    /// is closed. Failed: it is logged, and the next scan lets the mover decide again.
    public func finishWake(session: String, on target: ClaudeAccount, error: String?) {
        if let error {
            store.log([ClaudeAccountEvent("wake-failed", [("session", session), ("reason", error)])])
            return
        }
        _ = try? store.withState { engine.markWoken(session: session, on: target, state: &$0) }
    }

    // MARK: App

    /// What the app does with a team member's limit stop.
    public enum TeamVerdict: Equatable, Sendable {
        /// Today's pause (switch off, parked, failed, or no decision in time).
        case pauseAsToday
        /// The mover has not decided yet: look again later, do not pause now.
        case wait
        /// The member was moved. `rebindSince` is the move's time the first time (the app
        /// rebinds its process record to a process started after it), nil afterwards.
        case moved(rebindSince: Double?)
    }

    /// The verdict for one failed record of a team member's transcript.
    public func teamVerdict(recordID: String, transcriptPath: String?) -> TeamVerdict {
        guard !store.pool().isEmpty else { return .pauseAsToday }
        let now = clock()
        if let decision = store.peekState().decisions[recordID] {
            guard decision.outcome == .moved else { return .pauseAsToday }
            if decision.done { return .moved(rebindSince: decision.acknowledged ? nil : decision.at) }
            return now - decision.at < decisionWait ? .wait : .pauseAsToday
        }
        let failure = transcriptPath.flatMap { ClaudeUsageReader.failure(recordID: recordID, transcriptLines: ClaudeUsageReader.tailLines(ofFileAt: $0)) }
        switch failure {
        case let .usageLimit(_, _, _, at)?, let .loginDead(_, _, at)?:
            return now - (at ?? now) < decisionWait ? .wait : .pauseAsToday
        default:
            return .pauseAsToday
        }
    }

    /// Records that the app rebound a moved member, so it is done once.
    public func acknowledge(recordID: String) {
        _ = try? store.withState { $0.decisions[recordID]?.acknowledged = true }
    }

    /// When the wake time came: probes the earliest account (outside the lock), then returns
    /// each parked session that can start again with its account, or nil when none can (wake
    /// armed again, at most every 10 minutes). The caller must check each pane still runs its session
    /// (``ClaudeParkedSession/mayRespawn(paneSession:agentRunning:)``). Cheap when nothing is
    /// parked: reads the state file only.
    public func wakeIfDue() -> [(session: ClaudeParkedSession, target: ClaudeAccount)]? {
        let pool = store.pool()
        guard !pool.isEmpty, engine.dueWake(pool: pool, state: store.peekState(), now: clock()) != nil else { return nil }
        store.log(probe { state, now in engine.dueWake(pool: pool, state: state, now: now).map { [$0] } ?? [] })
        let result = try? store.withState { state -> ([(session: ClaudeParkedSession, target: ClaudeAccount)]?, [ClaudeAccountEvent]) in
            guard engine.dueWake(pool: pool, state: state, now: clock()) != nil else { return (nil, []) }
            let (woken, events) = engine.wake(pool: pool, state: &state, now: clock())
            return (woken.isEmpty ? nil : woken, events)
        }
        guard let result else { return nil }
        store.log(result.1)
        return result.0
    }

    /// Forgets what is known about one account (`cmux claude-account reset <id>`): its out
    /// mark, dead-login mark and reading; the next refresh reads it again. For a mark that is
    /// known to be wrong (live run 1 blamed the default login for slot 1's limit). Returns
    /// false for an id outside the pool.
    @discardableResult
    public func resetAccount(_ id: String, reason: String) -> Bool {
        guard store.pool().contains(where: { $0.id == id }) else { return false }
        let events = (try? store.withState { state -> [ClaudeAccountEvent] in
            let before = state.slots[id]
            state.slots[id] = ClaudeAccountSlotState()
            let was = before?.outUntil.map { ClaudeAccountEngine.iso($0) } ?? "none"
            return [ClaudeAccountEvent("reset", [("slot", id), ("was-out-until", was), ("reason", reason)])]
        }) ?? []
        store.log(events)
        return !events.isEmpty
    }

    /// Clears every parked session and the wake (the switch was turned off or on).
    public func clearParked() {
        let events = (try? store.withState { state -> [ClaudeAccountEvent] in
            guard !state.parked.isEmpty || state.wakeAt != nil else { return [] }
            let count = state.parked.count
            state.parked = []
            state.wakeAt = nil
            return [ClaudeAccountEvent("wake-dropped", [("sessions", String(count)), ("reason", "switch toggled")])]
        }) ?? []
        store.log(events)
    }

    /// Claims the accounts `select` names under the lock, probes them in parallel with the
    /// lock released, then stores the results under the lock. Returns the events.
    private func probe(_ select: (ClaudeAccountState, Double) -> [ClaudeAccount]) -> [ClaudeAccountEvent] {
        let now = clock()
        let claimed = (try? store.withState { state -> [ClaudeAccount] in
            let accounts = select(state, now)
            engine.claimProbes(accounts, state: &state, now: now)
            return accounts
        }) ?? []
        guard !claimed.isEmpty else { return [] }
        let results = ClaudeAccountProbeBatch.run(claimed, with: prober)
        return (try? store.withState { state -> [ClaudeAccountEvent] in
            zip(claimed, results).flatMap { engine.apply($1, to: $0, state: &state, now: clock()) }
        }) ?? []
    }

    /// Adds the session to an event's fields.
    private static func tagged(_ event: ClaudeAccountEvent, session: String) -> ClaudeAccountEvent {
        ClaudeAccountEvent(event.kind, [("session", session)] + event.fields)
    }
}
