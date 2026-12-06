import Foundation

// Team commands (6 Dec 2026): the pure decisions of `cmux team open|idle|close`.
// - The seat registry: `<team folder>/state/seats.tsv`, append-only, one `open` or `close` a
//   line (UTC time, seat, event, pane id, pane ref, role, model, account, session).
// - The team's account rule (the team scripts' `account_pick.py`): among accounts with room,
//   the one whose window resets soonest, headroom breaking ties, pool order after that.
// - The idle verdict of one seat, and the guard that refuses to close a seat.
// Nothing here reads or writes a file or a socket; the CLI gives the facts.

/// One seat of the registry, as its last `open` line wrote it.
public struct VmuxTeamSeat: Equatable, Sendable {
    public var seat: String
    public var surfaceID: String
    public var surfaceRef: String
    public var role: String
    public var model: String
    public var account: String
    public var session: String
    public var openedAt: String

    /// A seat from explicit values.
    public init(seat: String, surfaceID: String, surfaceRef: String, role: String, model: String, account: String, session: String, openedAt: String) {
        self.seat = seat
        self.surfaceID = surfaceID
        self.surfaceRef = surfaceRef
        self.role = role
        self.model = model
        self.account = account
        self.session = session
        self.openedAt = openedAt
    }

    /// The registry row of an event (`open` or `close`) of this seat at `when`.
    public func row(event: String, when: String) -> String {
        [when, seat, event, surfaceID, surfaceRef, role, model, account, session].joined(separator: "\t") + "\n"
    }
}

/// The seat registry and the decisions taken on it.
public enum VmuxTeamSeats {
    /// The seats open after the registry's lines: an `open` not followed by a `close` of the
    /// same seat. A malformed line is skipped. O(lines).
    public static func open(registry text: String) -> [String: VmuxTeamSeat] {
        var seats: [String: VmuxTeamSeat] = [:]
        for row in text.split(separator: "\n") {
            let cells = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cells.count == 9 else { continue }
            switch cells[2] {
            case "open":
                seats[cells[1]] = VmuxTeamSeat(seat: cells[1], surfaceID: cells[3], surfaceRef: cells[4], role: cells[5], model: cells[6], account: cells[7], session: cells[8], openedAt: cells[0])
            case "close":
                seats[cells[1]] = nil
            default:
                continue
            }
        }
        return seats
    }

    /// A ledger time (`2026-12-06T12:41:38Z`) as epoch seconds; nil when malformed.
    public static func epoch(_ when: String) -> Double? {
        ISO8601DateFormatter().date(from: when)?.timeIntervalSince1970
    }

    /// The UTC time as the ledger and the registry write it.
    public static func stamp(_ date: Date = Date()) -> String {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime]
        return format.string(from: date)
    }

    // MARK: Close guard

    /// Why a seat may not be closed yet, or nil when it may: its `HANDOVER.md` must exist, hold
    /// something, and be newer than the seat's last ledger line; and no open unit is built by it
    /// or waits on it. `handover` is the file's size and modification time (epoch s), nil when
    /// absent. O(lines + units).
    public static func closeRefusal(seat: String, lines: [VmuxLedgerLine], ledger: VmuxLedger, handover: (size: UInt64, modified: Double)?) -> String? {
        guard let handover, handover.size > 0 else { return "\(seat) not closed: seats/\(seat)/HANDOVER.md is missing or empty" }
        if let last = lines.last(where: { $0.seat == seat }), let moved = epoch(last.when), handover.modified <= moved {
            return "\(seat) not closed: HANDOVER.md is older than its last ledger event (\(last.unit) \(last.event) at \(last.when))"
        }
        for unit in ledger.openUnits where unit.builder == seat || ledger.waitsOn(unit).contains(seat) {
            return "\(seat) not closed: unit \(unit.name) is open (\(ledger.phase(unit)), waits on \(ledger.waitsOn(unit).joined(separator: ", ")))"
        }
        return nil
    }

    // MARK: Idle verdict

    /// What a seat is doing, from the facts the CLI gathered.
    public struct Activity: Equatable, Sendable {
        /// The pane's agent state from `system.agent_status` (`working`, `needs-you`, `done`,
        /// `idle`, `unknown`), nil when the seat has no pane or no live agent.
        public var state: String?
        /// Seconds since the agent's transcript last grew; nil when it has none.
        public var quietSeconds: Double?
        /// The open units that wait on this seat.
        public var owes: [String]

        /// Facts from explicit values.
        public init(state: String?, quietSeconds: Double?, owes: [String]) {
            self.state = state
            self.quietSeconds = quietSeconds
            self.owes = owes
        }
    }

    /// One word and its reason: `gone` (no live agent), `needs-you` (a question or permission),
    /// `silent` (working, or of unknown state, with no transcript growth for `silentAfter`
    /// seconds), `idle` (its turn ended while a unit waits on it: wake it), `free` (ended and
    /// owes nothing), `working`.
    public static func verdict(_ activity: Activity, silentAfter: Double) -> (word: String, why: String) {
        let quiet = activity.quietSeconds.map { "\(Int($0 / 60)) min since its transcript grew" } ?? "no transcript"
        let owes = activity.owes.isEmpty ? "" : ", owes \(activity.owes.joined(separator: ","))"
        guard let state = activity.state else { return ("gone", "no live agent in its pane\(owes)") }
        let stale = (activity.quietSeconds ?? .infinity) >= silentAfter
        switch state {
        case "needs-you":
            return ("needs-you", "waits for an answer in its pane\(owes)")
        case "done", "idle":
            return activity.owes.isEmpty ? ("free", "turn ended, owes nothing") : ("idle", "turn ended\(owes)")
        case "working":
            return stale ? ("silent", "working but \(quiet)\(owes)") : ("working", quiet + owes)
        default:
            return stale ? ("silent", "state \(state), \(quiet)\(owes)") : ("working", "state \(state), \(quiet)\(owes)")
        }
    }
}

extension ClaudeAccountPicker {
    /// The team rule for a new seat: among eligible accounts (not out, used below `ceiling` in
    /// every live window), the one whose 7-day window resets soonest (else its soonest window,
    /// else never), more headroom breaking ties, then pool order. An account with no reading
    /// counts as no headroom, as in `account_pick.py`. O(accounts x windows).
    public func soonestResetWithRoom(from pool: [ClaudeAccount], state: ClaudeAccountState, now: Double, ceiling: Double, excluding excluded: Set<String> = [], model: String? = nil) -> ClaudeAccount? {
        var picker = self
        picker.nearlyFull = ceiling
        var best: (account: ClaudeAccount, reset: Double, room: Double)?
        for account in pool where !excluded.contains(account.id) {
            let slot = state.slots[account.id] ?? ClaudeAccountSlotState()
            guard picker.isEligible(slot, now: now, model: model) else { continue }
            let room = picker.used(slot, now: now).map { 1 - $0 } ?? 0
            let reset = picker.weekReset(slot, now: now) ?? .infinity
            if best == nil || (reset, -room) < (best!.reset, -best!.room) { best = (account, reset, room) }
        }
        return best?.account
    }
}
