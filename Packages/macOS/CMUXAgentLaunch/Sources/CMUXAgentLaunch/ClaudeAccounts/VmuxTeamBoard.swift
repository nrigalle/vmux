import Foundation

// One team's board at one tick (unit 5): every seat's state and every fact to tell, from the
// snapshot and what the app knows of the panes. Pure: the app gathers the inputs (its panes, the
// hook fold, the message journal, the ledger lines it read) and acts on the result. Cost
// O(seats x (units + messages of the team)).

/// A team message as the board needs it (a record of the app's agent message journal).
public struct VmuxTeamMessage: Equatable, Sendable {
    public var id: String
    /// The sender's seat name (`team send` and `team ask` put it there; the digest is `vmux-team`).
    public var from: String
    /// The recipient's runtime pane id, upper case.
    public var toPane: String
    public var kind: String?
    /// Why it failed, nil unless it failed for another reason than being merged.
    public var failure: String?
    /// When it was written, epoch seconds.
    public var at: Double
    public var body: String

    /// A message from explicit values.
    public init(id: String, from: String, toPane: String, kind: String?, failure: String?, at: Double, body: String) {
        self.id = id
        self.from = from
        self.toPane = toPane.uppercased()
        self.kind = kind
        self.failure = failure
        self.at = at
        self.body = body
    }
}

/// What the app knows of one pane at a tick, by stable pane id.
public struct VmuxTeamPane: Equatable, Sendable {
    /// Every runtime id this pane had since the app started (its current one included), upper case.
    public var runtimeIDs: Set<String>
    /// Whether the app has the pane now; nil when not proven either way (just started).
    public var live: Bool?
    /// When the app first saw it missing, epoch seconds.
    public var goneSince: Double?
    /// Its hook record (the fold of its runtime ids' journal events).
    public var hook: VmuxTeamHookRecord?
    /// Live work processes under its agent (``VmuxTeamWork``); nil when its agent was not found.
    public var workProcesses: Int?
    /// When the app last saw work processes under its agent, epoch seconds.
    public var workSeenAt: Double?

    /// A pane from explicit values.
    public init(runtimeIDs: Set<String>, live: Bool?, goneSince: Double? = nil, hook: VmuxTeamHookRecord? = nil, workProcesses: Int? = nil, workSeenAt: Double? = nil) {
        self.runtimeIDs = Set(runtimeIDs.map { $0.uppercased() })
        self.live = live
        self.goneSince = goneSince
        self.hook = hook
        self.workProcesses = workProcesses
        self.workSeenAt = workSeenAt
    }
}

/// The board of one team at one tick.
public struct VmuxTeamBoard: Equatable, Sendable {
    public var views: [VmuxTeamSeatView]
    public var facts: [VmuxTeamFact]
    /// The digest's BOARD line.
    public var boardLine: String

    /// Failed messages older than this many seconds are history, not a wake-failed fact.
    public static let failureWindow: Double = 1_800

    /// Builds the board. `panes` by stable pane id (upper case); `moves[unit][seat]` is when that
    /// seat last wrote a ledger line on that unit; `stalled[unit]` why a unit is past `max=`
    /// (VmuxTeamSeats.stalled, awake time); `now` epoch seconds; `idleGrace` the seconds a seat
    /// stays idle owing a unit before it is `idle-owes` (the team's `[watch] idle_owes_minutes`).
    public static func build(snapshot: VmuxTeamSnapshot, lead configuredLead: String?, panes: [String: VmuxTeamPane], messages: [VmuxTeamMessage],
                             moves: [String: [String: Double]], stalled: [String: String], now: Double,
                             idleGrace: Double = VmuxTeamSeatProjection.defaultIdleGrace) -> VmuxTeamBoard {
        let ledger = snapshot.ledger()
        let lead = configuredLead ?? snapshot.lead?.seat
        let seats = Dictionary(snapshot.seats.map { ($0.seat, $0) }, uniquingKeysWith: { first, _ in first })
        var rows = snapshot.seats
        if let row = snapshot.lead, seats[row.seat] == nil { rows.append(row) }
        func pane(_ row: VmuxTeamSeat) -> VmuxTeamPane? {
            row.stableSurfaceID == VmuxLedger.none ? nil : panes[row.stableSurfaceID.uppercased()]
        }
        func panesOf(_ seat: String) -> Set<String> {
            guard let row = seats[seat] ?? (snapshot.lead?.seat == seat ? snapshot.lead : nil) else { return [] }
            return (pane(row)?.runtimeIDs ?? []).union([row.surfaceID.uppercased()])
        }
        var views: [VmuxTeamSeatView] = []
        var seatFacts: [String: VmuxTeamSeatFacts] = [:]
        for row in rows {
            let mine = panesOf(row.seat)
            let parent = VmuxLedger.isSeatName(row.parent) ? row.parent : lead
            let parentPanes = parent.map(panesOf) ?? []
            // An ask is open until its parent sends to the seat after it.
            let asks = messages.filter { $0.kind == "ask" && $0.from == row.seat && parentPanes.contains($0.toPane) }
                .filter { ask in !messages.contains { $0.from == parent && mine.contains($0.toPane) && $0.at > ask.at } }
                .sorted { $0.at < $1.at }
                .map { VmuxTeamAsk(id: $0.id, text: $0.body, at: $0.at) }
            let failed = messages.filter { $0.failure != nil && mine.contains($0.toPane) && now - $0.at <= failureWindow }.max { $0.at < $1.at }
            let found = pane(row)
            let facts = VmuxTeamSeatFacts(hook: found?.hook, paneLive: found?.live, goneSince: found?.goneSince, asks: asks,
                                          failedWake: failed.map { ($0.id, $0.failure ?? "failed", $0.at) },
                                          workProcesses: found?.workProcesses, workSeenAt: found?.workSeenAt)
            seatFacts[row.seat] = facts
            views.append(VmuxTeamSeatProjection.view(seat: row, facts: facts, ledger: ledger, stalled: stalled, now: now, idleGrace: idleGrace))
        }
        let gone = Set(views.filter { $0.state == .gone }.map(\.seat))
        var facts: [VmuxTeamFact] = []
        for view in views {
            guard let facts0 = seatFacts[view.seat] else { continue }
            if view.seat == lead {
                // The lead's own news has nobody above it: its gone line is for the board (adopt).
                if view.state == .gone {
                    let key = "\(view.seat)|gone|lead"
                    facts.append(VmuxTeamFact(key: key, seat: view.seat, kind: "gone", to: nil, line: "- lead \(view.seat) gone (\(view.why)): its seats wait. Take them: cmux team adopt [\(key)]", since: view.since))
                }
                continue
            }
            guard let row = seats[view.seat] else { continue }
            let to = VmuxTeamSeatProjection.recipient(of: row, seats: seats, lead: lead, gone: gone)
            let mine = panesOf(view.seat)
            var told = VmuxTeamSeatProjection.facts(of: view, facts: facts0, to: to, ledger: ledger, now: now)
            if let to {
                // Answered: the recipient sent to the seat, or moved the fact's unit.
                let sent = messages.filter { $0.from == to && mine.contains($0.toPane) }.map(\.at).max()
                for index in told.indices {
                    let unit = told[index].key.split(separator: "|").last.map(String.init)
                    let moved = unit.flatMap { moves[$0]?[to] }
                    told[index].answeredAt = [sent, moved].compactMap { $0 }.max()
                }
            }
            facts += told
        }
        facts += VmuxTeamSeatProjection.readyFacts(ledger: ledger, lead: lead)
        return VmuxTeamBoard(views: views, facts: facts, boardLine: VmuxTeamSeatProjection.board(views.filter { $0.seat != lead }, ledger: ledger))
    }
}
