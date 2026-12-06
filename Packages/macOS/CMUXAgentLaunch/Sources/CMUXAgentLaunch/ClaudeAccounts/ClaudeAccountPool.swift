import Foundation

// Vmux Claude account switch, part 2 of 5: the pool, its saved state and every decision.
//
// Pure value code: no file, process or clock of its own, so tests drive it on a fake clock.
// Times are seconds since 1970 (Double); usage is a fraction 0...1.
//
// Invariant B (no loop): a failure marks the failed account out first, and no session is ever
// placed on an account that is out. A session therefore moves at most (pool size - 1) times
// per reset window, whatever the probes claim, and then parks until the earliest reset.

/// One Claude login of the pool: the default login (no slot folder) or a slot folder.
public struct ClaudeAccount: Codable, Equatable, Hashable, Sendable {
    /// `default`, or the slot folder's name (`1`, `2`, `3`...).
    public var id: String
    /// The slot folder given as `CLAUDE_SECURESTORAGE_CONFIG_DIR`; nil for the default login.
    public var directory: String?

    /// The login Claude uses with no slot variable.
    public static let defaultLogin = ClaudeAccount(id: "default", directory: nil)

    /// Creates an account from explicit values.
    public init(id: String, directory: String?) {
        self.id = id
        self.directory = directory
    }
}

/// What is known about one account.
public struct ClaudeAccountSlotState: Codable, Equatable, Sendable {
    /// The last probe or failure reading, and when it was taken.
    public var reading: ClaudeUsageReading?
    public var readAt: Double?
    /// Not used before this time: set by a real limit, cleared only by time passing.
    public var outUntil: Double?
    public var outReason: String?
    /// When ``outUntil`` was last set; nil in older state files (an old mark). A reading that
    /// says "allowed" ends the mark only ``ClaudeAccountEngine/recheckOutEvery`` after it.
    public var outSince: Double?
    /// When the login was found dead; skipped for ``ClaudeAccountPicker/loginRetry`` after it.
    public var needsLoginSince: Double?
    /// Sessions placed on it since its last reading (amendment C).
    public var placedSinceRead: Int
    /// The last probe attempt, answered or not: a failed probe is not tried again before
    /// ``ClaudeAccountEngine/freshFor`` (review round 1, P1-2).
    public var probedAt: Double?
    /// Model-only limits by model family (`fable`): only sessions of that model avoid the
    /// account until then; other models still use it (live run 2).
    public var modelOutUntil: [String: Double]?
    /// When each ``modelOutUntil`` mark was last set, by family (install A, 16 Nov 2026); nil in
    /// older state files. A live reply of that family newer than this ends the mark early.
    public var modelOutSince: [String: Double]?
    /// Past readings as `[time, used fraction]`, oldest first, for the burn rate and the
    /// forecast (bounded by ``ClaudeAccountEngine/historyKept``); nil in older state files.
    public var history: [[Double]]?

    /// Creates an empty state.
    public init(reading: ClaudeUsageReading? = nil, readAt: Double? = nil, outUntil: Double? = nil, outReason: String? = nil, needsLoginSince: Double? = nil, placedSinceRead: Int = 0, probedAt: Double? = nil) {
        self.reading = reading
        self.readAt = readAt
        self.outUntil = outUntil
        self.outReason = outReason
        self.needsLoginSince = needsLoginSince
        self.placedSinceRead = placedSinceRead
        self.probedAt = probedAt
    }
}

/// What was decided for one failed turn, stored under the failed transcript record's id.
public struct ClaudeAccountDecision: Codable, Equatable, Sendable {
    /// The three outcomes of a failure.
    public enum Outcome: String, Codable, Sendable {
        /// The session was given another account.
        case moved
        /// Every account is out: the session waits for the earliest reset.
        case parked
        /// The move could not be done (no resume command, respawn refused): today's pause.
        case failed
    }

    public var outcome: Outcome
    public var session: String
    public var from: String
    public var to: String?
    public var at: Double
    /// Set by the mover once the pane was respawned on the new account.
    public var done: Bool
    /// Set once the app rebound a moved team member's process record.
    public var acknowledged: Bool
    /// How many times a respawn was decided for this record (nil in older state files: 1).
    /// Bounded by ``ClaudeAccountEngine/maximumAttempts`` (robustness pass, 12 Nov 2026).
    public var attempts: Int?
    /// Set when the session stays on its account and only its model changes (install A, item
    /// 3(b)): the model it is switched to. The outcome is then `moved` with `to == from`, so a
    /// tool built before 16 Nov reads a move like any other and never decides it again once done.
    public var inPlaceModel: String?
    /// Set when a move to another account also changes the session's model (the owner's rule,
    /// 6 Dec 2026: a Fable session moves to Opus once no account has Fable left): the model
    /// the respawn runs on. Nil keeps the session's model; nil in older state files.
    public var model: String?

    /// Creates a decision from explicit values.
    public init(outcome: Outcome, session: String, from: String, to: String?, at: Double, done: Bool = false, acknowledged: Bool = false, attempts: Int? = nil, inPlaceModel: String? = nil, model: String? = nil) {
        self.model = model
        self.attempts = attempts
        self.inPlaceModel = inPlaceModel
        self.outcome = outcome
        self.session = session
        self.from = from
        self.to = to
        self.at = at
        self.done = done
        self.acknowledged = acknowledged
    }
}

/// A session waiting for an account, with what is needed to start it again.
public struct ClaudeParkedSession: Codable, Equatable, Sendable {
    public var session: String
    public var from: String
    public var workspaceID: String?
    public var surfaceID: String?
    /// The resume command without the account selection, which is prepended at wake.
    public var command: String?
    public var at: Double
    /// The session's model family (`fable`), so the wake avoids an account where only that
    /// model is out; nil when unknown or in older state files.
    public var model: String?
    /// The same resume on ``ClaudeAccountPicker/opusModel``, for a wake that finds no account
    /// with the session's model left (the owner's rule 2); nil in older state files.
    public var opusCommand: String?
    /// Set by ``ClaudeAccountEngine/wake(pool:state:now:)`` on a returned entry that must start
    /// on Opus: the waker then runs ``opusCommand``. Never stored.
    public var wokenOnOpus: Bool?

    /// Creates a parked entry from explicit values.
    public init(session: String, from: String, workspaceID: String?, surfaceID: String?, command: String?, at: Double, model: String? = nil, opusCommand: String? = nil) {
        self.model = model
        self.opusCommand = opusCommand
        self.session = session
        self.from = from
        self.workspaceID = workspaceID
        self.surfaceID = surfaceID
        self.command = command
        self.at = at
    }

    /// Whether the wake may respawn this entry's pane: the session the pane's hooks report
    /// now is this one and its Claude process still runs. Anything else (a shell, a build,
    /// another session, a closed pane) is left alone (review round 1, P1-3).
    public func mayRespawn(paneSession: String?, agentRunning: Bool) -> Bool {
        agentRunning && paneSession == session
    }
}

/// Everything saved in `state.json`.
public struct ClaudeAccountState: Codable, Equatable, Sendable {
    public var slots: [String: ClaudeAccountSlotState]
    /// Decisions by failed record id; the newest ``ClaudeAccountState/keptDecisions`` are kept.
    public var decisions: [String: ClaudeAccountDecision]
    public var parked: [ClaudeParkedSession]
    /// When the parked sessions are looked at again; nil when none waits.
    public var wakeAt: Double?
    /// The account each session was last placed on, by session id (bounded).
    public var placements: [String: String]
    /// When each session was last moved ahead of a limit, by session id (bounded with the
    /// placements); nil in older state files. Stops a session from moving back and forth.
    public var drains: [String: Double]?

    static let keptDecisions = 200
    static let keptPlacements = 500

    /// Creates an empty state.
    public init(slots: [String: ClaudeAccountSlotState] = [:], decisions: [String: ClaudeAccountDecision] = [:], parked: [ClaudeParkedSession] = [], wakeAt: Double? = nil, placements: [String: String] = [:]) {
        self.slots = slots
        self.decisions = decisions
        self.parked = parked
        self.wakeAt = wakeAt
        self.placements = placements
    }

    /// Drops the oldest decisions beyond the bound.
    mutating func trim() {
        if decisions.count > Self.keptDecisions {
            let oldest = decisions.sorted { $0.value.at < $1.value.at }.prefix(decisions.count - Self.keptDecisions)
            for (key, _) in oldest { decisions[key] = nil }
        }
        if placements.count > Self.keptPlacements { placements = [:] }
        if (drains?.count ?? 0) > Self.keptPlacements { drains = [:] }
    }
}

/// One line of `switch.log`: what happened, never a secret.
public struct ClaudeAccountEvent: Equatable, Sendable {
    public var kind: String
    public var fields: [(String, String)]

    /// Creates an event; fields keep their order in the log line.
    public init(_ kind: String, _ fields: [(String, String)] = []) {
        self.kind = kind
        self.fields = fields
    }

    /// Compares kinds and fields in order.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kind == rhs.kind && lhs.fields.map { "\($0.0)=\($0.1)" } == rhs.fields.map { "\($0.0)=\($0.1)" }
    }
}

/// One answer of ``ClaudeAccountPicker/choose(from:state:now:excluding:model:)``: the account,
/// and whether a Fable session must run Opus there because no account has Fable left.
public struct ClaudeAccountChoice: Equatable, Sendable {
    public var account: ClaudeAccount
    /// True when the session asked for Fable and runs ``ClaudeAccountPicker/opusModel`` instead.
    public var fallsBackToOpus: Bool

    /// Creates a choice from explicit values.
    public init(account: ClaudeAccount, fallsBackToOpus: Bool) {
        self.account = account
        self.fallsBackToOpus = fallsBackToOpus
    }
}

/// Chooses an account from cached readings. Thresholds are fractions of a window.
///
/// The owner's rule (6 Dec 2026), the one order every placement uses (launch, move, wake):
/// 1. A Fable session goes to an account that still has Fable (no Fable mark).
/// 2. When no account has Fable left, it runs Opus (``choose(from:state:now:excluding:model:)``).
/// 3. Any session goes to the account whose 7-day window resets soonest and still has room:
///    the accounts that reset soonest are filled first, so no token expires unused while an
///    account that resets in days is drained. More room, then pool order, break ties; an
///    account with no known reset comes after every known one.
/// Pure: same state and clock, same answer (``scripts/account_pick.py`` of the Vmux team
/// implements the same order and is tested on the same case table).
public struct ClaudeAccountPicker: Sendable {
    /// The model family that falls back to Opus when no account has it left.
    public static let fableFamily = "fable"
    /// The model a Fable session runs when no account has Fable left.
    public static let opusModel = "claude-opus-5-5"
    /// The family of ``opusModel``: the fallback avoids accounts where Opus alone is out.
    public static let opusFamily = "opus"
    /// A window at or above this is treated as full (no room).
    public var nearlyFull = 0.95
    /// Headroom one placed session is assumed to use until the next reading (amendment C);
    /// used by the drain only, never by the pick order (it hid an account resetting tomorrow
    /// with 30 % left behind one resetting in six days).
    public var placementCost = 0.10
    /// Headroom given to an account with no reading yet.
    public var unknownHeadroom = 0.15
    /// How long a dead login is skipped before it is probed again, seconds.
    public var loginRetry: Double = 3_600
    /// How long a window with no reset time counts after its reading, seconds: a full
    /// window without a reset must not block an account for ever (review P2).
    public var unknownWindowLife: Double = 3_600

    /// Creates a picker with the plan's thresholds.
    public init() {}

    /// Whether an account can take a session now; with `model` (a family such as `fable`),
    /// also that no model-only limit of that family is active there.
    public func isEligible(_ slot: ClaudeAccountSlotState, now: Double, model: String? = nil) -> Bool {
        if let model, let until = slot.modelOutUntil?[model], now < until { return false }
        if let since = slot.needsLoginSince, now < since + loginRetry { return false }
        // A rejected reading is turned into `outUntil` (with its floor) when it is stored.
        if let until = slot.outUntil, now < until { return false }
        return !liveWindows(slot, now: now).contains { $0.utilization >= nearlyFull }
    }

    /// Tokens left as a fraction: the tightest live window, less the sessions placed since.
    /// The drain's measure (amendment C); the pick uses ``room(_:now:)``.
    public func headroom(_ slot: ClaudeAccountSlotState, now: Double) -> Double {
        room(slot, now: now) - placementCost * Double(slot.placedSinceRead)
    }

    /// Tokens left as a fraction of the tightest live window; ``unknownHeadroom`` with none.
    public func room(_ slot: ClaudeAccountSlotState, now: Double) -> Double {
        let windows = liveWindows(slot, now: now)
        return windows.isEmpty ? unknownHeadroom : 1 - (windows.map(\.utilization).max() ?? 0)
    }

    /// The account to use, or nil when none is eligible: the soonest 7-day reset among the
    /// eligible accounts (rule 3), then the most room, then pool order. O(pool).
    public func pick(from pool: [ClaudeAccount], state: ClaudeAccountState, now: Double, excluding excluded: Set<String> = [], model: String? = nil) -> ClaudeAccount? {
        let candidates = pool.enumerated().compactMap { index, account -> (Double, Double, Int, ClaudeAccount)? in
            let slot = state.slots[account.id] ?? ClaudeAccountSlotState()
            guard !excluded.contains(account.id), isEligible(slot, now: now, model: model) else { return nil }
            return (weekReset(slot, now: now) ?? .infinity, -room(slot, now: now), index, account)
        }
        return candidates.min { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }?.3
    }

    /// The owner's rules 1 and 2: a Fable session keeps Fable on the soonest-reset account that
    /// still has it; with none, it gets the soonest-reset account with room and runs Opus.
    /// Other families are only kept off accounts where that family is out. Nil: nothing usable.
    public func choose(from pool: [ClaudeAccount], state: ClaudeAccountState, now: Double, excluding excluded: Set<String> = [], model: String? = nil) -> ClaudeAccountChoice? {
        if let account = pick(from: pool, state: state, now: now, excluding: excluded, model: model) {
            return ClaudeAccountChoice(account: account, fallsBackToOpus: false)
        }
        guard model == Self.fableFamily, let account = pick(from: pool, state: state, now: now, excluding: excluded, model: Self.opusFamily) else { return nil }
        return ClaudeAccountChoice(account: account, fallsBackToOpus: true)
    }

    /// The earliest time an account of the pool may be usable again, with that account; nil
    /// when every account needs a login and none will retry. With `model`, a model-only limit
    /// of that family delays its account too.
    public func earliestRelease(from pool: [ClaudeAccount], state: ClaudeAccountState, now: Double, model: String? = nil) -> (account: ClaudeAccount, at: Double)? {
        pool.compactMap { account -> (ClaudeAccount, Double)? in
            let slot = state.slots[account.id] ?? ClaudeAccountSlotState()
            var times: [Double] = [now]
            if let since = slot.needsLoginSince { times.append(since + loginRetry) }
            if let until = slot.outUntil { times.append(until) }
            if let model, let until = slot.modelOutUntil?[model] { times.append(until) }
            for window in liveWindows(slot, now: now) where window.utilization >= nearlyFull {
                times.append(window.resetsAt ?? (slot.readAt ?? now) + unknownWindowLife)
            }
            return (account, times.max() ?? now)
        }.min { $0.1 < $1.1 }.map { (account: $0.0, at: $0.1) }
    }

    /// The fraction used of the tightest live window; nil with no live reading.
    public func used(_ slot: ClaudeAccountSlotState, now: Double) -> Double? {
        liveWindows(slot, now: now).map(\.utilization).max()
    }

    /// Windows that have not reset yet; a window past its reset counts as empty.
    func liveWindows(_ slot: ClaudeAccountSlotState, now: Double) -> [ClaudeUsageWindow] {
        (slot.reading?.windows ?? []).filter { now < ($0.resetsAt ?? (slot.readAt ?? now) + unknownWindowLife) }
    }

    /// The reset of the 7-day window (else of the soonest window), when it is still ahead.
    func weekReset(_ slot: ClaudeAccountSlotState, now: Double) -> Double? {
        let windows = liveWindows(slot, now: now)
        return windows.first { $0.kind == "seven_day" }?.resetsAt ?? windows.compactMap(\.resetsAt).min()
    }
}

/// The state transitions of the switch. Each returns the log events it caused.
public struct ClaudeAccountEngine: Sendable {
    public var picker = ClaudeAccountPicker()
    /// A reading younger than this is not probed again, seconds (plan: once per 10 min).
    public var freshFor: Double = 600
    /// Out time when a limit gives no reset, seconds.
    public var unknownResetOut: Double = 3_600
    /// Shortest out time of any limit, seconds: a reset in the past, 0 or a second away
    /// (clock skew, a changed field) must still take the account out (invariant B, review P1).
    public var minimumOut: Double = 600
    /// An account that cannot take a session (out mark, full window) is read again this often,
    /// seconds, and an "allowed" reading ends its out mark once the mark is this old: the
    /// server can reset a limit before the time it announced (14 Nov 2026: two accounts stayed
    /// "out until Thursday" for hours after an early reset). Invariant B then reads: at most
    /// one move onto an account per this interval, even with a probe that lies.
    public var recheckOutEvery: Double = 1_800
    /// A parked session older than the longest window (7 days) is dropped, never woken.
    public var maximumPark: Double = 8 * 86_400
    /// A limit record older than this is history, not a reason to move (review P2), seconds.
    public var maximumRecordAge: Double = 900
    /// Delay after a reset before the wake probe, and the shortest re-arm, seconds.
    public var wakeDelay: Double = 60
    public var minimumRearm: Double = 600
    /// Most respawns decided for one failed record, the first included; then it stays failed
    /// (a refused respawn is tried again, but never without end).
    public var maximumAttempts = 4
    /// Shortest time between two tries for one record, seconds.
    public var retryDelay: Double = 8
    /// A move decided but never reported done or failed is taken as lost after this long
    /// (its mover was killed), seconds.
    public var inFlightLife: Double = 60
    /// The same for a model switch in place, which types `/model`, waits for its answer and
    /// sends a continue prompt (install A), seconds.
    public var inPlaceFlightLife: Double = 300
    /// Shortest time between two tries of a switch in place that did not happen (a dialog or
    /// a draft in the prompt, or `/model` not confirmed), seconds: the person may need minutes.
    public var inPlaceRetryDelay: Double = 300
    /// How much newer than a model mark a live reply of that family must be to end it, seconds
    /// (fix round 1, P2-4): on 15 Nov 2026 a Fable reply already in flight landed 1 s after
    /// account 1's Fable mark (17:14:46, 17:14:47), and the limit itself 2 s later.
    public var modelMarkProofAge: Double = 120

    // Moving ahead of a limit (drain). A session at rest leaves an account that is about to
    // run out, so no turn ever fails. Invariant D (no ping-pong): the target must have at
    // least ``drainTargetHeadroom`` left and ``drainGain`` more than the source, and one
    // session is drained at most once per ``drainRest``.
    /// Used fraction at which an account's resting sessions start to leave.
    public var drainAt = 0.85
    /// Sessions also leave when the burn rate would fill the account within this, seconds.
    public var drainLead: Double = 1_200
    /// Least headroom of a drain target, and least gain over the source (fractions).
    public var drainTargetHeadroom = 0.40
    public var drainGain = 0.25
    /// Shortest time between two drains of one session, seconds.
    public var drainRest: Double = 3_600
    /// A source reading older than this is not acted on, seconds.
    public var drainReadingLife: Double = 900
    /// Readings kept per account, and the span the burn rate looks back over, seconds.
    public var historyKept = 24
    public var historySpan: Double = 7_200
    /// Shortest span between the first and last sample of a burn rate, seconds.
    public var minimumRateSpan: Double = 540

    /// Creates an engine with the plan's values.
    public init() {}

    /// Whether a decision may be made again for its record: the move was refused, its mover
    /// died before reporting, or the session was parked and is no longer in the parked list
    /// (the wake could not restart it). Never once done, and at most ``maximumAttempts`` times.
    public func mayRetry(_ decision: ClaudeAccountDecision, state: ClaudeAccountState, now: Double) -> Bool {
        guard !decision.done, (decision.attempts ?? 1) < maximumAttempts else { return false }
        switch decision.outcome {
        case .failed: return now - decision.at >= (decision.inPlaceModel == nil ? retryDelay : inPlaceRetryDelay)
        case .moved: return now - decision.at >= (decision.inPlaceModel == nil ? inFlightLife : inPlaceFlightLife)
        case .parked: return now - decision.at >= retryDelay && !state.parked.contains { $0.session == decision.session }
        }
    }

    /// The failure at the end of a transcript that still needs the mover: a real limit or a
    /// dead login (amendment A), current, and not decided for good. This replaces the
    /// stopgap's "rejected in the last 6 lines" test, which missed a limit record followed by
    /// 7 or more hook and monitor lines (session 0565f39e, 12 Nov 2026).
    /// - Parameter inPlaceModel: For a team seat with item 3(b) on (install A), the model it
    ///   switches to: a model-only limit it was parked for is pending too, so it goes to that
    ///   model instead of waiting for the wake, but only when the switch can happen (fix round
    ///   1, P2-3: a parked seat that cannot switch came back at every scan, for nothing).
    public func pendingFailure(transcriptLines lines: [String], state: ClaudeAccountState, now: Double, inPlaceModel: String? = nil) -> ClaudeTurnFailure? {
        guard let failure = ClaudeUsageReader.lastFailure(transcriptLines: lines) else { return nil }
        if case .other = failure { return nil }
        // A record with a decision is known work, whatever its age (a session woken after
        // its reset); only a record never seen before can be too old.
        if let known = state.decisions[failure.recordID] {
            if mayRetry(known, state: state, now: now) { return failure }
            guard let inPlaceModel, case let .usageLimit(_, _, limitType, _) = failure, ClaudeUsageReader.isModelScoped(limitType: limitType),
                  mayDecideInPlace(known, state: state, now: now) else { return nil }
            // The same tests `decideInPlace` makes: another family, an account with room.
            let family = ClaudeUsageReader.lastModelFamily(transcriptLines: lines) ?? ClaudeUsageReader.limitModelFamily(transcriptLines: lines)
            guard let family, family != ClaudeTranscriptEvidence.family(of: inPlaceModel),
                  picker.isEligible(state.slots[known.from] ?? ClaudeAccountSlotState(), now: now) else { return nil }
            return failure
        }
        return isCurrent(failure, now: now) ? failure : nil
    }

    /// Whether a failure record is still a reason to act: young, or a limit whose reset is
    /// still ahead (a session found at its limit after the watcher was down for an hour is
    /// still at its limit). An old record with no reset ahead is history (review P2).
    public func isCurrent(_ failure: ClaudeTurnFailure, now: Double) -> Bool {
        guard let at = failure.at, now - at > maximumRecordAge else { return true }
        if case let .usageLimit(_, resetsAt?, _, _) = failure { return resetsAt > now }
        return false
    }

    /// Marks the failed account out (or its login dead) before anything else is chosen.
    /// A failure already decided changes nothing.
    /// - Parameter model: The failed session's model family; with a model-only limit
    ///   (``ClaudeUsageReader/isModelScoped(limitType:apiError:)``) only that family is marked
    ///   out. Without a known family the whole account is marked out (safe side).
    public func markFailed(_ failure: ClaudeTurnFailure, on account: ClaudeAccount, state: inout ClaudeAccountState, now: Double, model: String? = nil) -> [ClaudeAccountEvent] {
        guard state.decisions[failure.recordID] == nil else { return [] }
        var slot = state.slots[account.id] ?? ClaudeAccountSlotState()
        defer { state.slots[account.id] = slot }
        switch failure {
        case let .usageLimit(_, resetsAt, limitType, _) where model != nil && ClaudeUsageReader.isModelScoped(limitType: limitType):
            let family = model ?? ""
            let floor = now + (resetsAt == nil ? unknownResetOut : minimumOut)
            let until = max(resetsAt ?? 0, floor, slot.modelOutUntil?[family] ?? 0)
            slot.modelOutUntil = (slot.modelOutUntil ?? [:]).merging([family: until]) { _, new in new }
            slot.modelOutSince = (slot.modelOutSince ?? [:]).merging([family: now]) { _, new in new }
            return [ClaudeAccountEvent("mark-out", [("slot", account.id), ("model", family), ("reason", limitType ?? "model_limit"), ("reset", Self.iso(until)), ("record", failure.recordID)])]
        case let .usageLimit(_, resetsAt, limitType, _):
            let until = outTime(resetsAt: resetsAt, slot: slot, now: now)
            slot.outUntil = until
            slot.outSince = now
            slot.outReason = limitType ?? "usage_limit"
            return [ClaudeAccountEvent("mark-out", [("slot", account.id), ("reason", slot.outReason ?? ""), ("reset", Self.iso(until)), ("record", failure.recordID)])]
        case let .loginDead(_, error, _):
            slot.needsLoginSince = now
            return [ClaudeAccountEvent("needs-login", [("slot", account.id), ("reason", error)])]
        case let .other(_, error):
            return [ClaudeAccountEvent("ignored", [("slot", account.id), ("reason", error.isEmpty ? "not a usage limit" : error)])]
        }
    }

    /// The end of an out mark: the server's reset, never sooner than ``minimumOut`` from now
    /// (``unknownResetOut`` without a reset), never shortening an earlier mark.
    func outTime(resetsAt: Double?, slot: ClaudeAccountSlotState, now: Double) -> Double {
        let floor = now + (resetsAt == nil ? unknownResetOut : minimumOut)
        return max(resetsAt ?? 0, floor, slot.outUntil ?? 0)
    }

    /// Accounts worth probing: eligible now with a last attempt (answered or failed) older
    /// than ``freshFor``, or unusable for a limit (never a dead login, which has its own
    /// retry) and neither probed nor marked for ``recheckOutEvery``.
    public func staleAccounts(in pool: [ClaudeAccount], state: ClaudeAccountState, now: Double, excluding excluded: Set<String> = []) -> [ClaudeAccount] {
        pool.filter { account in
            let slot = state.slots[account.id] ?? ClaudeAccountSlotState()
            let last = max(slot.readAt ?? -.infinity, slot.probedAt ?? -.infinity)
            guard !excluded.contains(account.id) else { return false }
            if picker.isEligible(slot, now: now) { return now - last >= freshFor }
            if let since = slot.needsLoginSince, now < since + picker.loginRetry { return false }
            return now - max(last, slot.outSince ?? -.infinity) >= recheckOutEvery
        }
    }

    /// Marks accounts as being probed now, so no other process probes them meanwhile.
    public func claimProbes(_ accounts: [ClaudeAccount], state: inout ClaudeAccountState, now: Double) {
        for account in accounts { state.slots[account.id, default: ClaudeAccountSlotState()].probedAt = now }
    }

    /// Stores a probe's result. A rejected reading marks the account out until its reset. An
    /// allowed reading with room left ends an out mark only once the mark is
    /// ``recheckOutEvery`` old (a probe that lies cannot cause a fast loop); parked sessions
    /// are then looked at right away.
    public func apply(_ result: ClaudeProbeResult, to account: ClaudeAccount, state: inout ClaudeAccountState, now: Double) -> [ClaudeAccountEvent] {
        var slot = state.slots[account.id] ?? ClaudeAccountSlotState()
        slot.probedAt = now
        defer { state.slots[account.id] = slot }
        switch result {
        case let .reading(reading):
            slot.reading = reading
            slot.readAt = now
            if let used = picker.used(slot, now: now) {
                slot.history = Array(((slot.history ?? []) + [[now, used]]).suffix(historyKept))
            }
            slot.placedSinceRead = 0
            slot.needsLoginSince = nil
            var cleared: [ClaudeAccountEvent] = []
            if reading.rejected {
                if slot.outUntil.map({ now >= $0 }) ?? true { slot.outSince = now }
                slot.outUntil = outTime(resetsAt: reading.resetsAt, slot: slot, now: now)
                slot.outReason = reading.limitType ?? "usage_limit"
            } else if let until = slot.outUntil, now < until, now - (slot.outSince ?? -.infinity) >= recheckOutEvery,
                      (picker.used(slot, now: now) ?? 0) < picker.nearlyFull {
                slot.outUntil = nil
                slot.outReason = nil
                slot.outSince = nil
                cleared = [ClaudeAccountEvent("out-cleared", [("slot", account.id), ("was-out-until", Self.iso(until)), ("reason", "allowed reading")])]
                if !state.parked.isEmpty { state.wakeAt = now }
            }
            let used = reading.windows.map { "\($0.kind):\(Int(($0.utilization * 100).rounded()))%" }.joined(separator: ",")
            return [ClaudeAccountEvent("probe", [("slot", account.id), ("status", reading.rejected ? "rejected" : "allowed"), ("used", used.isEmpty ? "none" : used)])] + cleared
        case .needsLogin:
            slot.needsLoginSince = now
            return [ClaudeAccountEvent("needs-login", [("slot", account.id), ("reason", "probe")])]
        case let .failed(reason):
            return [ClaudeAccountEvent("probe-failed", [("slot", account.id), ("reason", reason)])]
        }
    }

    // MARK: Burn rate and drain

    /// How fast an account fills, as a fraction of its window per hour; nil without two
    /// samples at least ``minimumRateSpan`` apart inside ``historySpan``. Samples before the
    /// last drop (a window reset) are left out. Never negative.
    public func burnRate(_ slot: ClaudeAccountSlotState, now: Double) -> Double? {
        var samples = (slot.history ?? []).filter { $0.count == 2 && now - $0[0] <= historySpan }
        if let drop = samples.indices.dropFirst().last(where: { samples[$0][1] < samples[$0 - 1][1] }) {
            samples = Array(samples[drop...])
        }
        guard let first = samples.first, let last = samples.last, last[0] - first[0] >= minimumRateSpan else { return nil }
        return max(0, (last[1] - first[1]) / ((last[0] - first[0]) / 3_600))
    }

    /// When the account reaches ``ClaudeAccountPicker/nearlyFull`` at its burn rate; nil when
    /// the rate is unknown or zero, or the window resets first.
    public func forecastFull(_ slot: ClaudeAccountSlotState, now: Double) -> Double? {
        guard let used = picker.used(slot, now: now), let read = slot.readAt, let rate = burnRate(slot, now: now), rate > 0 else { return nil }
        let at = read + max(0, picker.nearlyFull - used) / rate * 3_600
        if let reset = picker.weekReset(slot, now: now), reset <= at { return nil }
        return at
    }

    /// Whether resting sessions should leave this account now: a fresh reading at or above
    /// ``drainAt``, or one the burn rate fills within ``drainLead``. Never an account that is
    /// out (its sessions fail and take the mover's path).
    public func shouldDrain(_ slot: ClaudeAccountSlotState, now: Double) -> Bool {
        guard let read = slot.readAt, now - read <= drainReadingLife, picker.isEligible(slot, now: now),
              let used = picker.used(slot, now: now) else { return false }
        if used >= drainAt { return true }
        guard let rate = burnRate(slot, now: now) else { return false }
        return used + rate * drainLead / 3_600 >= picker.nearlyFull
    }

    /// The account a resting session should move to ahead of a limit, or nil: its account is
    /// not draining, it was drained less than ``drainRest`` ago, or no other account is
    /// clearly better (invariant D). Among good targets the soonest 7-day reset wins.
    public func drainTarget(session: String, from account: ClaudeAccount, pool: [ClaudeAccount], state: ClaudeAccountState, now: Double, model: String? = nil) -> ClaudeAccount? {
        let source = state.slots[account.id] ?? ClaudeAccountSlotState()
        guard shouldDrain(source, now: now) else { return nil }
        if let last = state.drains?[session], now - last < drainRest { return nil }
        let left = picker.headroom(source, now: now)
        let targets = pool.enumerated().compactMap { index, other -> (Int, ClaudeAccount, Double)? in
            let slot = state.slots[other.id] ?? ClaudeAccountSlotState()
            // A target needs a reading of its own: an unknown account is never a refuge.
            guard other.id != account.id, picker.isEligible(slot, now: now, model: model), picker.used(slot, now: now) != nil else { return nil }
            let room = picker.headroom(slot, now: now)
            guard room >= drainTargetHeadroom, room - left >= drainGain else { return nil }
            return (index, other, picker.weekReset(slot, now: now) ?? .infinity)
        }
        return targets.min { ($0.2, $0.0) < ($1.2, $1.0) }?.1
    }

    /// Records a drain: the session is placed on the target (amendment C) and rests there.
    public func markDrained(session: String, from account: ClaudeAccount, to target: ClaudeAccount, state: inout ClaudeAccountState, now: Double) -> [ClaudeAccountEvent] {
        note(session: session, on: target, state: &state)
        state.drains = (state.drains ?? [:]).merging([session: now]) { _, new in new }
        let used = picker.used(state.slots[account.id] ?? ClaudeAccountSlotState(), now: now).map { "\(Int(($0 * 100).rounded()))%" } ?? "?"
        return [ClaudeAccountEvent("drain", [("session", session), ("from", account.id), ("to", target.id), ("used", used)])]
    }

    /// Places a new launch by the owner's rule (``ClaudeAccountPicker/choose(from:state:now:excluding:model:)``),
    /// recorded for amendment C; nil when none is eligible (the launch then keeps today's
    /// behaviour). `model` is the launch's model family (`fable`), nil when unknown.
    public func placeLaunch(session: String?, pool: [ClaudeAccount], state: inout ClaudeAccountState, now: Double, model: String? = nil) -> (ClaudeAccountChoice?, [ClaudeAccountEvent]) {
        guard let choice = picker.choose(from: pool, state: state, now: now, model: model) else {
            return (nil, [ClaudeAccountEvent("launch-none", [("session", session ?? "-")] + (model.map { [("model", $0)] } ?? []))])
        }
        note(session: session, on: choice.account, state: &state)
        let switched = choice.fallsBackToOpus ? [("model", ClaudeAccountPicker.opusModel)] : []
        return (choice, [ClaudeAccountEvent("launch-pick", [("session", session ?? "-"), ("slot", choice.account.id)] + switched)])
    }

    /// Records that a session runs on an account (a launch that already chose one counts too).
    /// A session already placed there is not counted twice (a move, then its respawned launch).
    public func note(session: String?, on account: ClaudeAccount, state: inout ClaudeAccountState) {
        if let session, state.placements[session] == account.id { return }
        state.slots[account.id, default: ClaudeAccountSlotState()].placedSinceRead += 1
        if let session { state.placements[session] = account.id }
        state.trim()
    }

    /// Decides what a failed session does after ``markFailed``: move to an eligible account
    /// other than the failed one, or park until the earliest release. A failure decided
    /// before returns its stored decision unchanged.
    /// - Parameter preferred: The family and model id the session wants instead of `model`
    ///   (a Fable launch now on Opus); the move switches to it when the rule places it there.
    public func decide(_ failure: ClaudeTurnFailure, session: String, from account: ClaudeAccount, pool: [ClaudeAccount], parking: ClaudeParkedSession, state: inout ClaudeAccountState, now: Double, model: String? = nil, preferred: (family: String, model: String)? = nil) -> (ClaudeAccountDecision, ClaudeAccount?, [ClaudeAccountEvent]) {
        let previous = state.decisions[failure.recordID]
        if let known = previous, !mayRetry(known, state: state, now: now) {
            return (known, pool.first { $0.id == known.to }, [])
        }
        // A retry counts up from the earlier tries; the first decision is try 1.
        let attempt = (previous.map { $0.attempts ?? 1 } ?? 0) + 1
        let tried = attempt > 1 ? [("attempt", String(attempt))] : []
        // The failed account was just marked out, so it is excluded. A session parked earlier
        // may go back to it once its reset has passed (it is picked only if no longer out).
        // A model-only limit marked only that model out: the account stays open to the Opus
        // fallback (rule 2), and its model mark already keeps the failed model off it.
        let excluded: Set<String> = previous?.outcome == .parked || Self.isModelOnly(failure, model: model) ? [] : [account.id]
        if let choice = picker.choose(from: pool, state: state, now: now, excluding: excluded, model: preferred?.family ?? model) {
            let target = choice.account
            note(session: session, on: target, state: &state)
            // The model the respawn runs: Opus on the fallback (unless already Opus), the
            // preferred model when it is placed, else the session's own.
            let switched = choice.fallsBackToOpus
                ? (model == ClaudeAccountPicker.opusFamily ? nil : ClaudeAccountPicker.opusModel)
                : preferred?.model
            let decision = ClaudeAccountDecision(outcome: .moved, session: session, from: account.id, to: target.id, at: now, attempts: attempt, model: switched)
            state.decisions[failure.recordID] = decision
            state.trim()
            let modelPart = switched.map { [("model", $0)] } ?? []
            return (decision, target, [ClaudeAccountEvent("move", [("session", session), ("from", account.id), ("to", target.id)] + modelPart + tried)])
        }
        let decision = ClaudeAccountDecision(outcome: .parked, session: session, from: account.id, to: nil, at: now, attempts: attempt)
        state.decisions[failure.recordID] = decision
        state.parked.removeAll { $0.session == session }
        var entry = parking
        entry.model = preferred?.family ?? model ?? parking.model
        state.parked.append(entry)
        var events = [ClaudeAccountEvent("park", [("session", session), ("from", account.id)])]
        events += armWake(pool: pool, state: &state, now: now, rearm: false)
        state.trim()
        return (decision, nil, events)
    }

    /// Whether a failure record was written before the process that runs the session now
    /// started: then an earlier process wrote it (a relaunch or a move since), maybe on
    /// another account, and it says nothing about this one. One second of slack for the
    /// kernel's whole-second start time. False when either time is unknown.
    public func predatesProcess(_ failure: ClaudeTurnFailure, processStart: Double?) -> Bool {
        guard let processStart, let at = failure.at else { return false }
        return at < processStart - 1
    }

    /// Whether `failure` is a limit of one model family only (``markFailed`` then marked only
    /// that family out).
    static func isModelOnly(_ failure: ClaudeTurnFailure, model: String?) -> Bool {
        guard model != nil, case let .usageLimit(_, _, limitType, _) = failure else { return false }
        return ClaudeUsageReader.isModelScoped(limitType: limitType)
    }

    /// Records that a decided move could not be carried out, so the app pauses as today.
    public func markMoveFailed(recordID: String, reason: String, state: inout ClaudeAccountState) -> [ClaudeAccountEvent] {
        guard var decision = state.decisions[recordID] else { return [] }
        decision.outcome = .failed
        state.decisions[recordID] = decision
        let attempt = decision.attempts ?? 1
        var events = [ClaudeAccountEvent("move-failed", [("session", decision.session), ("reason", reason), ("attempt", String(attempt))])]
        if attempt >= maximumAttempts {
            events.append(ClaudeAccountEvent("move-gave-up", [("session", decision.session), ("record", recordID), ("attempts", String(attempt))]))
        }
        return events
    }

    /// Records that the wake restarted a parked session: its parked decisions become moves
    /// that are done. A session the wake could not restart keeps its parked decision, which
    /// ``mayRetry(_:state:now:)`` then lets the mover decide again.
    public func markWoken(session: String, on target: ClaudeAccount, state: inout ClaudeAccountState) {
        for (id, decision) in state.decisions where decision.session == session && decision.outcome == .parked {
            var moved = decision
            moved.outcome = .moved
            moved.to = target.id
            moved.done = true
            state.decisions[id] = moved
        }
    }

    // MARK: Install A (16 Nov 2026)

    /// Item 3(b): a model-only limit (a Fable limit) on an account that still has credit keeps
    /// the session on its account and switches its model in place, instead of moving it or
    /// parking it. Records a decision `moved` to the same account with ``ClaudeAccountDecision/inPlaceModel``
    /// (no new enum case: older tools read it as a move). Nil, and nothing recorded, when it
    /// does not apply: not a model-only limit, the failed model is the target's family
    /// already, or the account cannot take a session (an account-wide limit or a full window).
    /// Call after ``markFailed(_:on:state:now:model:)``.
    /// - Parameters:
    ///   - failedFamily: The failed session's model family (`fable`).
    ///   - targetModel: The model to switch to (`claude-opus-5-5`).
    ///   - pool: The accounts; the switch happens only where the owner's rule (6 Dec 2026) puts
    ///     the session: no account has the failed family left, and the soonest-reset account
    ///     with room for the target model is this one. Otherwise the session moves (rule 1:
    ///     to an account with Fable left; rule 3: to the soonest-reset account on Opus).
    public func decideInPlace(_ failure: ClaudeTurnFailure, session: String, on account: ClaudeAccount, failedFamily: String?, targetModel: String, pool: [ClaudeAccount], state: inout ClaudeAccountState, now: Double) -> (ClaudeAccountDecision, [ClaudeAccountEvent])? {
        guard case let .usageLimit(_, _, limitType, _) = failure, ClaudeUsageReader.isModelScoped(limitType: limitType),
              let failedFamily, failedFamily != ClaudeTranscriptEvidence.family(of: targetModel),
              picker.isEligible(state.slots[account.id] ?? ClaudeAccountSlotState(), now: now),
              picker.pick(from: pool, state: state, now: now, model: failedFamily) == nil,
              picker.pick(from: pool, state: state, now: now, model: ClaudeTranscriptEvidence.family(of: targetModel))?.id == account.id else { return nil }
        let previous = state.decisions[failure.recordID]
        if let previous, !mayDecideInPlace(previous, state: state, now: now) { return nil }
        let attempt = (previous.map { $0.attempts ?? 1 } ?? 0) + 1
        let decision = ClaudeAccountDecision(outcome: .moved, session: session, from: account.id, to: account.id, at: now, attempts: attempt, inPlaceModel: targetModel)
        state.decisions[failure.recordID] = decision
        // A session parked for this limit by an older tool is no longer waiting.
        state.parked.removeAll { $0.session == session }
        if state.parked.isEmpty { state.wakeAt = nil }
        state.trim()
        let tried = attempt > 1 ? [("attempt", String(attempt))] : []
        return (decision, [ClaudeAccountEvent("model-switch", [("session", session), ("slot", account.id), ("from-model", failedFamily), ("to-model", targetModel)] + tried)])
    }

    /// Whether a switch in place may be decided for a record that already has a decision: when
    /// ``mayRetry(_:state:now:)`` allows it, and also when the session was parked for it and
    /// not woken yet (parked by a tool built before 16 Nov, or before its team started).
    public func mayDecideInPlace(_ decision: ClaudeAccountDecision, state: ClaudeAccountState, now: Double) -> Bool {
        if decision.outcome == .parked, !decision.done, (decision.attempts ?? 1) < maximumAttempts { return true }
        return mayRetry(decision, state: state, now: now)
    }

    /// Gives every active model mark without a set time (written by a tool built before
    /// 16 Nov) the time `now`: the mark was set before now, so a reply newer than now is
    /// surely newer than the mark. Returns whether anything changed.
    public func stampModelMarks(state: inout ClaudeAccountState, now: Double) -> Bool {
        var changed = false
        for (id, original) in state.slots {
            var slot = original
            for (family, until) in original.modelOutUntil ?? [:] where now < until && original.modelOutSince?[family] == nil {
                slot.modelOutSince = (slot.modelOutSince ?? [:]).merging([family: now]) { _, new in new }
            }
            if slot != original {
                state.slots[id] = slot
                changed = true
            }
        }
        return changed
    }

    /// Item 8: ends a model mark when a live session on that account wrote a reply of that
    /// family at least ``modelMarkProofAge`` after the mark's set time, and after its own
    /// process start (a moved session's older replies belong to another account: 16 Nov 2026,
    /// 12:41:17), from a transcript that does not end on a failure. A mark with no set time is
    /// never ended here (``stampModelMarks(state:now:)`` gives it one). Parked sessions are
    /// looked at again at once.
    /// - Parameters:
    ///   - reply: The session's last real reply.
    ///   - processStart: Its Claude process's start, seconds since 1970.
    ///   - endsOnFailure: The session's transcript ends on an API error (its last request
    ///     failed after that reply).
    public func clearModelMark(account: ClaudeAccount, reply: ClaudeReply, processStart: Double, endsOnFailure: Bool = false, state: inout ClaudeAccountState, now: Double) -> [ClaudeAccountEvent] {
        guard !endsOnFailure, let family = reply.family, let at = reply.at, var slot = state.slots[account.id],
              let until = slot.modelOutUntil?[family], now < until,
              let since = slot.modelOutSince?[family], at >= since + modelMarkProofAge, at > processStart else { return [] }
        slot.modelOutUntil?[family] = nil
        slot.modelOutSince?[family] = nil
        state.slots[account.id] = slot
        if !state.parked.isEmpty { state.wakeAt = now }
        return [ClaudeAccountEvent("model-out-cleared", [("slot", account.id), ("model", family), ("was-out-until", Self.iso(until)), ("reason", "live \(family) reply")])]
    }

    /// Item 7: a parked session that ran a turn again (resumed by hand, or on another model)
    /// is no longer waiting: its entry is dropped and its parked decisions closed as
    /// ``markWoken(session:on:state:)`` closes them, so ``mayRetry(_:state:now:)`` never lets
    /// the mover decide again for that old record.
    /// - Parameter account: The account the session runs on now (its process's own), else the
    ///   one it was parked from.
    public func dropParked(session: String, on account: ClaudeAccount, state: inout ClaudeAccountState) -> [ClaudeAccountEvent] {
        guard let entry = state.parked.first(where: { $0.session == session }) else { return [] }
        state.parked.removeAll { $0.session == session }
        if state.parked.isEmpty { state.wakeAt = nil }
        markWoken(session: session, on: account, state: &state)
        return [ClaudeAccountEvent("park-dropped", [("session", session), ("from", entry.from), ("on", account.id), ("reason", "the session ran a turn")])]
    }

    /// A parked session's model family. An entry without one (written by an older tool, such
    /// as the copy inside a Vmux built before 14 Nov 2026) takes the family of the model-only
    /// limit active on the account it came from, which is the likely reason it was parked.
    func parkedModel(_ parked: ClaudeParkedSession, state: ClaudeAccountState, now: Double) -> String? {
        parked.model ?? state.slots[parked.from]?.modelOutUntil?.filter { now < $0.value }.keys.sorted().first
    }

    /// The earliest release over the parked sessions, each with its own model family.
    func nextRelease(pool: [ClaudeAccount], state: ClaudeAccountState, now: Double) -> (account: ClaudeAccount, at: Double)? {
        // A parked Fable session can also wake on Opus (the owner's rule 2), so its release is
        // the sooner of Fable's and Opus's.
        let families = state.parked.isEmpty ? [nil] : Array(Set(state.parked.map { parkedModel($0, state: state, now: now) }))
        let models = families + (families.contains(ClaudeAccountPicker.fableFamily) ? [ClaudeAccountPicker.opusFamily] : [])
        return models.compactMap { picker.earliestRelease(from: pool, state: state, now: now, model: $0) }.min { $0.at < $1.at }
    }

    /// The account to probe when the wake time came, or nil before it (or with none parked).
    public func dueWake(pool: [ClaudeAccount], state: ClaudeAccountState, now: Double) -> ClaudeAccount? {
        guard !state.parked.isEmpty, let wakeAt = state.wakeAt, now >= wakeAt else { return nil }
        return nextRelease(pool: pool, state: state, now: now)?.account ?? pool.first
    }

    /// After the wake probe: each parked session goes to the account picked for its own model
    /// (a Fable session never to an account where only Fable is out). Sessions with no account
    /// stay parked and the wake is armed again at the next release, never sooner than
    /// ``minimumRearm``.
    public func wake(pool: [ClaudeAccount], state: inout ClaudeAccountState, now: Double) -> ([(session: ClaudeParkedSession, target: ClaudeAccount)], [ClaudeAccountEvent]) {
        let current = state.parked.filter { now - $0.at < maximumPark }
        let dropped = state.parked.count - current.count
        var woken: [(session: ClaudeParkedSession, target: ClaudeAccount)] = []
        var waiting: [ClaudeParkedSession] = []
        for parked in current {
            // Picked one by one, by the owner's rule: a Fable session with no Fable left
            // anywhere wakes on Opus (its entry's ``ClaudeParkedSession/opusCommand``).
            guard let choice = picker.choose(from: pool, state: state, now: now, model: parkedModel(parked, state: state, now: now)) else {
                waiting.append(parked)
                continue
            }
            let target = choice.account
            note(session: parked.session, on: target, state: &state)
            var entry = parked
            entry.wokenOnOpus = choice.fallsBackToOpus ? true : nil
            woken.append((session: entry, target: target))
        }
        state.parked = waiting
        state.wakeAt = nil
        var events: [ClaudeAccountEvent] = []
        var slots: [String] = []
        for entry in woken where !slots.contains(entry.target.id) { slots.append(entry.target.id) }
        for slot in slots {
            events.append(ClaudeAccountEvent("wake", [("result", "usable"), ("slot", slot), ("sessions", String(woken.filter { $0.target.id == slot }.count))]))
        }
        if dropped > 0 { events.append(ClaudeAccountEvent("wake-dropped", [("sessions", String(dropped)), ("reason", "parked longer than 8 days")])) }
        for entry in woken {
            events.append(ClaudeAccountEvent("move", [("session", entry.session.session), ("from", entry.session.from), ("to", entry.target.id), ("reason", "wake")]))
        }
        if !waiting.isEmpty {
            events.append(ClaudeAccountEvent("wake", [("result", "still out"), ("sessions", String(waiting.count))]))
            events += armWake(pool: pool, state: &state, now: now, rearm: true)
        }
        return (woken, events)
    }

    /// Sets the wake time from the earliest release of the parked sessions (plus ``wakeDelay``).
    private func armWake(pool: [ClaudeAccount], state: inout ClaudeAccountState, now: Double, rearm: Bool) -> [ClaudeAccountEvent] {
        guard let release = nextRelease(pool: pool, state: state, now: now) else {
            state.wakeAt = nil
            return [ClaudeAccountEvent("all-out", [("next", "none: every login needs the user")])]
        }
        var at = release.at + wakeDelay
        if rearm { at = max(at, now + minimumRearm) }
        state.wakeAt = at
        return [ClaudeAccountEvent("all-out", [("next", Self.iso(at)), ("slot", release.account.id)])]
    }

    /// UTC ISO 8601 text of a time, for the log.
    static func iso(_ seconds: Double) -> String {
        ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: seconds))
    }
}

/// What one probe of an account found.
public enum ClaudeProbeResult: Equatable, Sendable {
    /// The server's reading.
    case reading(ClaudeUsageReading)
    /// The login is gone or refused.
    case needsLogin
    /// No answer usable (timeout, no event); nothing is changed but the log.
    case failed(String)
}
