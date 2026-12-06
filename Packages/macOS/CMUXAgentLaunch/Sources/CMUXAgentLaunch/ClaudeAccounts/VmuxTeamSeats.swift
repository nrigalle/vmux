import Foundation

// Team commands (6 Dec 2026): the pure decisions of `cmux team open|idle|close`.
// - The seat registry: `<team folder>/state/seats.tsv`, append-only, one `open` or `close` a
//   line (UTC time, seat, event, workspace id, pane id, pane ref, stable pane id, role, model,
//   account, session, parent). The stable pane id survives a Vmux restore, which re-mints the
//   others. `parent` is the seat that opened it (`TEAM_SEAT` of the caller), `-` when unknown.
// - The team's account rule (the team scripts' `account_pick.py`): among accounts with room,
//   the one whose window resets soonest, headroom breaking ties, pool order after that.
// - The idle verdict of one seat, and the guard that refuses to close a seat.
// Nothing here reads or writes a file or a socket; the CLI gives the facts.

/// One seat of the registry, as its last `open` line wrote it.
public struct VmuxTeamSeat: Equatable, Sendable {
    public var seat: String
    public var workspaceID: String
    public var surfaceID: String
    public var surfaceRef: String
    /// `CMUX_STABLE_SURFACE_ID` of the pane; `-` when not known.
    public var stableSurfaceID: String
    public var role: String
    public var model: String
    public var account: String
    public var session: String
    public var openedAt: String
    /// The seat that opened this one, `-` when unknown.
    public var parent: String = VmuxLedger.none

    /// A seat from explicit values.
    public init(seat: String, workspaceID: String, surfaceID: String, surfaceRef: String, stableSurfaceID: String, role: String, model: String, account: String, session: String, openedAt: String) {
        self.seat = seat
        self.workspaceID = workspaceID
        self.surfaceID = surfaceID
        self.surfaceRef = surfaceRef
        self.stableSurfaceID = stableSurfaceID
        self.role = role
        self.model = model
        self.account = account
        self.session = session
        self.openedAt = openedAt
    }

    /// The registry row of an event (`open` or `close`) of this seat at `when`.
    public func row(event: String, when: String) -> String {
        [when, seat, event, workspaceID, surfaceID, surfaceRef, stableSurfaceID, role, model, account, session, parent].joined(separator: "\t") + "\n"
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
            guard cells.count == 12 else { continue }
            switch cells[2] {
            case "open":
                var seat = VmuxTeamSeat(seat: cells[1], workspaceID: cells[3], surfaceID: cells[4], surfaceRef: cells[5], stableSurfaceID: cells[6], role: cells[7], model: cells[8], account: cells[9], session: cells[10], openedAt: cells[0])
                seat.parent = cells[11]
                seats[cells[1]] = seat
            case "close":
                seats[cells[1]] = nil
            default:
                continue
            }
        }
        return seats
    }

    /// The seats whose last registry line is a `close`: closed, and not opened again. O(lines).
    public static func closed(registry text: String) -> Set<String> {
        var last: [String: String] = [:]
        for row in text.split(separator: "\n") {
            let cells = row.split(separator: "\t", omittingEmptySubsequences: false)
            if cells.count == 12, cells[2] == "open" || cells[2] == "close" { last[String(cells[1])] = String(cells[2]) }
        }
        return Set(last.filter { $0.value == "close" }.keys)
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

    // MARK: Lineage

    /// The seats above `seat`: its parent, that one's parent, and so on (a loop stops).
    public static func ancestors(of seat: String, in seats: [String: VmuxTeamSeat]) -> [String] {
        var found: [String] = []
        var current = seats[seat]?.parent
        while let name = current, name != VmuxLedger.none, !found.contains(name), name != seat {
            found.append(name)
            current = seats[name]?.parent
        }
        return found
    }

    /// Why `caller` may not close (or otherwise control) `seat`, nil when it may: a seat
    /// controls only the panes it opened and their descendants. A caller with no seat name
    /// (the person's own terminal) and a seat with no recorded parent are not limited.
    public static func controlRefusal(caller: String?, seat: String, seats: [String: VmuxTeamSeat]) -> String? {
        guard let caller, !caller.isEmpty, caller != seat, let parent = seats[seat]?.parent, parent != VmuxLedger.none else { return nil }
        let lineage = ancestors(of: seat, in: seats)
        if lineage.contains(caller) { return nil }
        return "\(seat) was opened by \(lineage.joined(separator: " < ")), not by \(caller) or a seat it opened"
    }

    // MARK: Close guard

    /// Why a seat may not be closed yet, or nil when it may: its `HANDOVER.md` must exist, hold
    /// something, and be newer than the seat's last ledger line; no open unit is built by it or
    /// waits on it; and no mailbox line waits undelivered (`undelivered`, the lines past its read
    /// mark: closing would lose them; TEAM-REVIEW finding 7). `handover` is the file's size and
    /// modification time (epoch s), nil when absent. O(lines + units).
    public static func closeRefusal(seat: String, lines: [VmuxLedgerLine], ledger: VmuxLedger, handover: (size: UInt64, modified: Double)?, undelivered: ClosedRange<Int>? = nil) -> String? {
        guard let handover, handover.size > 0 else { return "\(seat) not closed: seats/\(seat)/HANDOVER.md is missing or empty" }
        if let last = lines.last(where: { $0.seat == seat }), let moved = epoch(last.when), handover.modified <= moved {
            return "\(seat) not closed: HANDOVER.md is older than its last ledger event (\(last.unit) \(last.event) at \(last.when))"
        }
        for unit in ledger.openUnits where unit.builder == seat || ledger.waitsOn(unit).contains(seat) {
            return "\(seat) not closed: unit \(unit.name) is open (\(ledger.phase(unit)), waits on \(ledger.waitsOn(unit).joined(separator: ", ")))"
        }
        if let undelivered {
            let which = undelivered.count == 1 ? "line \(undelivered.lowerBound)" : "lines \(undelivered.lowerBound)-\(undelivered.upperBound)"
            return "\(seat) not closed: mailbox \(which) not delivered yet (deliver them with cmux team deliver \(seat), or mark them read)"
        }
        return nil
    }

    // MARK: Unit clocks

    /// One reading of this computer's clocks: when (epoch s), which boot (its boot time) and
    /// the seconds slept since that boot (continuous minus absolute machine time).
    public struct ClockReading: Equatable, Sendable {
        public var at: Double
        public var boot: Double
        public var slept: Double

        /// A reading from explicit values.
        public init(at: Double, boot: Double, slept: Double) {
            self.at = at
            self.boot = boot
            self.slept = slept
        }
    }

    /// Seconds awake between `from` and `now`: the span less the sleep counted since the last
    /// reading at or before `from` in the same boot. With no such reading the whole span counts
    /// (the clock cannot prove sleep it did not see). O(readings).
    public static func awake(from: Double, now: ClockReading, readings: [ClockReading]) -> Double {
        let span = max(0, now.at - from)
        guard let base = readings.filter({ $0.boot == now.boot && $0.at <= from }).max(by: { $0.at < $1.at }) else { return span }
        return max(0, span - max(0, now.slept - base.slept))
    }

    /// The units over a clock: not started `first=` minutes after the spec, or open `max=`
    /// minutes after its start, counting only time awake. One line each: `unit: why`.
    public static func stalled(ledger: VmuxLedger, now: ClockReading, readings: [ClockReading]) -> [String] {
        ledger.openUnits.compactMap { unit in
            if !unit.started, let first = unit.firstLimit, let opened = epoch(unit.openedAt) {
                let minutes = awake(from: opened, now: now, readings: readings) / 60
                if minutes > first { return "\(unit.name): not started \(Self.minutes(minutes, measured: true)) min after its spec (first=\(Self.minutes(first)))" }
            }
            if unit.started, let limit = unit.maxLimit, let started = epoch(unit.startedAt) {
                let minutes = awake(from: started, now: now, readings: readings) / 60
                if minutes > limit { return "\(unit.name): open \(Self.minutes(minutes, measured: true)) min since its start (max=\(Self.minutes(limit)))" }
            }
            return nil
        }
    }

    /// Minutes as written back to a person: up to two decimals with no trailing zero, so a
    /// limit reads as it was given (`first=0.05` stays `0.05`, never `0`; TEAM-REVIEW finding
    /// 10); a `measured` span of 10 minutes or more is whole minutes.
    public static func minutes(_ value: Double, measured: Bool = false) -> String {
        if measured && value >= 10 { return String(Int(value.rounded(.down))) }
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    // MARK: Idle gate

    /// The unit a seat may not go idle on yet, with the reason given back to it, or nil: the
    /// first open unit it builds that has no staged or held event (phase `spec` or `started`)
    /// and no unmet `after=`, unless the seat was already stopped once for that unit (`gated`).
    /// A check on a ledger fact, never on prose; once per unit, so a seat is never held in a loop.
    public static func idleGate(seat: String, ledger: VmuxLedger, gated: Set<String>) -> (unit: String, reason: String)? {
        for unit in ledger.openUnits where unit.builder == seat && !gated.contains(unit.name) && ledger.blockers(unit).isEmpty {
            let phase = ledger.phase(unit)
            guard phase == "spec" || phase == "started" else { continue }
            return (unit.name, "unit \(unit.name) is still open on you (\(phase)) with no staged or held event: stage it with \(ledger.command) \(unit.name) staged <hash> <proof>, or say why with \(ledger.command) \(unit.name) decide - - \"<question>\"; this stop is refused once")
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

    /// One word and its reason: `stopped` (no live agent), `blocked` (a question or permission),
    /// `silent` (working, or of unknown state, with no transcript growth for `silentAfter`
    /// seconds), `idle` (its turn ended while a unit waits on it: wake it), `free` (ended and
    /// owes nothing), `working`.
    public static func verdict(_ activity: Activity, silentAfter: Double) -> (word: String, why: String) {
        let quiet = activity.quietSeconds.map { "\(Int($0 / 60)) min since its transcript grew" } ?? "no transcript"
        let owes = activity.owes.isEmpty ? "" : ", owes \(activity.owes.joined(separator: ","))"
        guard let state = activity.state else { return ("stopped", "no live agent in its pane\(owes)") }
        let stale = (activity.quietSeconds ?? .infinity) >= silentAfter
        switch state {
        case "needs-you":
            return ("blocked", "waits for an answer in its pane\(owes)")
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
