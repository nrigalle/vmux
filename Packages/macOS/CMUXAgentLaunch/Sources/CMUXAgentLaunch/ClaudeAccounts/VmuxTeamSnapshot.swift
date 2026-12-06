import Foundation

// Team store (DESIGN.md §1, unit 1): `snapshot.json`, a team's state after both of its logs
// (`ledger.tsv`, `seats.tsv`), rewritten under the team lock at each append by atomic rename.
// Readers (hooks, the board, the app) get seats, open units, needs-now and the plan head in one
// read instead of a replay.
//
// It is also the replay's checkpoint: each log's covered bytes (inode, offset) let the next
// writer apply only the bytes past them, so an append costs O(new bytes + snapshot), never
// O(log); only `team fsck` replays a log from its first byte. Units kept in full: the open ones,
// and a closed one whose question is still open (the only line the rules accept on a closed
// unit answers it). Every other closed unit is kept as how and when it ended, all that `after=`
// and the refusals read of it (about 40 bytes a unit). Invariant, proven on 2,000 generated
// lines: the restored ledger equals the full replay for a log whose lines passed
// `VmuxLedger.refusal`, which every writer checks (these commands and the team scripts alike).

/// How many bytes of one log a reader has applied, and on which file (its inode): a log
/// replaced under the same name, or cut shorter, is read again from its first byte.
public struct VmuxTeamCover: Codable, Equatable, Sendable {
    public var inode: UInt64
    public var offset: Int

    /// A cover of `offset` bytes of the file `inode`; the default covers nothing.
    public init(inode: UInt64 = 0, offset: Int = 0) {
        self.inode = inode
        self.offset = offset
    }
}

/// The plan's head line and where the lead is in its steps (`- [ ]` and `- [x]` lines).
public struct VmuxTeamPlanHead: Codable, Equatable, Sendable {
    public var head: String
    /// The first step not ticked, counted from 1; 0 when every step is ticked.
    public var step: Int
    public var steps: Int
    /// The text of that step, empty when none is left.
    public var current: String

    /// A plan head from explicit values.
    public init(head: String, step: Int, steps: Int, current: String) {
        self.head = head
        self.step = step
        self.steps = steps
        self.current = current
    }

    /// Whether a plan line is a step, and whether it is ticked.
    static func stepMark(_ line: Substring) -> (ticked: Bool, text: String)? {
        let trimmed = line.drop { $0 == " " || $0 == "\t" }
        for (mark, ticked) in [("- [ ]", false), ("- [x]", true), ("- [X]", true)] where trimmed.hasPrefix(mark) {
            return (ticked, trimmed.dropFirst(mark.count).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    /// The head of a plan's text: its first non-empty line without heading marks, its steps
    /// and the first one not ticked; nil for an empty plan. O(plan size).
    public static func parse(_ text: String) -> VmuxTeamPlanHead? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        let head = first.drop { $0 == "#" || $0 == " " }.trimmingCharacters(in: .whitespaces)
        let steps = lines.compactMap(stepMark)
        let open = steps.firstIndex { !$0.ticked }
        return VmuxTeamPlanHead(head: head, step: open.map { $0 + 1 } ?? 0, steps: steps.count, current: open.map { steps[$0].text } ?? "")
    }
}

/// A closed unit reduced to how and when it ended.
public struct VmuxTeamClosedUnit: Codable, Equatable, Sendable {
    public var closed: String
    public var since: String
}

/// One team's state after its logs; see the file comment for what it keeps and why.
public struct VmuxTeamSnapshot: Codable, Equatable, Sendable {
    /// The format this code writes; a snapshot of another version is rebuilt from the logs.
    /// 2 (unit 3): a unit keeps its staged proof and that file's sha256, so an older snapshot
    /// is rebuilt once and every staged unit gets them from its log.
    public static let currentVersion = 2

    public var version = Self.currentVersion
    /// The ledger's configured lead the units were replayed with (a team file's `[team] lead`);
    /// a snapshot replayed with another lead is rebuilt.
    public var ledgerLead: String?
    public var ledgerCover = VmuxTeamCover()
    public var seatsCover = VmuxTeamCover()
    /// The units kept in full, in the order their first line came.
    public var units: [VmuxLedgerUnit] = []
    /// Every other unit, closed: name to how and when.
    public var closed: [String: VmuxTeamClosedUnit] = [:]
    /// The open seats, by name.
    public var seats: [VmuxTeamSeat] = []
    /// The team's lead pane (its `lead` row), nil when none was recorded.
    public var lead: VmuxTeamSeat?
    /// "Needs you now" lines the app writes (unit 5); kept as they are by every other writer.
    public var needsNow: [String] = []
    /// The head of `plan.md`, nil when there is none.
    public var plan: VmuxTeamPlanHead?
    /// When this snapshot was written (UTC).
    public var updatedAt = ""

    /// An empty snapshot for a ledger replayed with `ledgerLead`.
    public init(ledgerLead: String?) {
        self.ledgerLead = ledgerLead
    }

    // MARK: Ledger

    /// The ledger these units make, ready to judge and apply the next line. O(units).
    public func ledger(command: String = "cmux team ledger") -> VmuxLedger {
        var all: [String: VmuxLedgerUnit] = [:]
        var order: [String] = []
        for unit in units {
            all[unit.name] = unit
            order.append(unit.name)
        }
        for (name, end) in closed.sorted(by: { $0.key < $1.key }) where all[name] == nil {
            var unit = VmuxLedgerUnit(name: name)
            unit.closed = end.closed
            unit.since = end.since
            all[name] = unit
            order.append(name)
        }
        return VmuxLedger(lead: ledgerLead, command: command, units: all, order: order)
    }

    /// Stores a ledger's units: in full when open or asked, else reduced. O(units).
    public mutating func keep(_ ledger: VmuxLedger) {
        units = []
        for name in ledger.order {
            guard let unit = ledger.units[name] else { continue }
            if unit.closed.isEmpty || !unit.asked.isEmpty {
                units.append(unit)
                closed[name] = nil
            } else {
                closed[name] = VmuxTeamClosedUnit(closed: unit.closed, since: unit.since)
            }
        }
    }

    /// Applies ledger lines in order, as the full replay does (no judging: each passed the
    /// rules when it was written). O(units + lines x checkers).
    public mutating func apply(ledgerLines lines: [VmuxLedgerLine]) {
        guard !lines.isEmpty else { return }
        var ledger = ledger()
        for line in lines { _ = ledger.apply(line) }
        keep(ledger)
    }

    /// Forgets every unit (their log was replaced: it is replayed from its first byte).
    public mutating func resetLedger() {
        units = []
        closed = [:]
        ledgerCover = VmuxTeamCover()
    }

    // MARK: Seats

    /// Applies registry rows (`open`, `close`, `lead`) in order; seats stay sorted by name.
    /// O(seats + rows).
    public mutating func apply(seatRows text: Substring) {
        guard !text.isEmpty else { return }
        var open = Dictionary(uniqueKeysWithValues: seats.map { ($0.seat, $0) })
        for row in text.split(separator: "\n") { VmuxTeamSeats.apply(row: row, seats: &open, lead: &lead) }
        seats = open.values.sorted { $0.seat < $1.seat }
    }

    /// Forgets every seat and the lead (their log was replaced).
    public mutating func resetSeats() {
        seats = []
        lead = nil
        seatsCover = VmuxTeamCover()
    }

    /// The snapshot as stored: compact JSON with sorted keys, so equal states give equal bytes.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}
