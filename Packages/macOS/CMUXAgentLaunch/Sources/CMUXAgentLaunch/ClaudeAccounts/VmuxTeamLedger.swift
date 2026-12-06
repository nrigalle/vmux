import Foundation

// Team commands (6 Dec 2026): the ledger of units behind `cmux team ledger`, a port of the
// team scripts' `ledger_state.py`, so one `state/ledger.tsv` is read and judged the same way by
// both. Append-only, one event a line, seven tab-separated fields: UTC time, unit, seat, event,
// hash, proof, note.
//
// `spec` opens a unit and names its seats in the note (`builder=A checkers=B,C lander=D`, then
// free words; the lander is the lead when not named, nobody with `lander=-`). The builder
// logs `start`, then `staged` with the exact hash; each checker `cleared` or `held` on that hash;
// the lander `landed`. A new staged hash voids every verdict. `decide` hands the unit to the lead
// until `decided`, except a question on a hash every checker cleared (it stays owed to its
// lander). `dropped` closes it. A unit without a lander closes when every checker cleared it.
// `after=u1,u2` in a spec makes a unit wait for those units: it is ready (and its builder told)
// once each of them landed or closed done; `start` is refused before that.
// No role is imposed: "the lead" of a unit is the team's configured lead when there is one, else
// the seat that opened the unit (its `spec` author).
//
// Pure: nothing is read or written here. Replay is O(lines) time and O(units) memory; judging
// or applying one new line after it is O(checkers).

/// One event of the ledger, as written.
public struct VmuxLedgerLine: Equatable, Sendable {
    public var when: String
    public var unit: String
    public var seat: String
    public var event: String
    public var digest: String
    public var proof: String
    public var note: String

    /// Creates a line from its seven fields.
    public init(when: String, unit: String, seat: String, event: String, digest: String, proof: String, note: String) {
        self.when = when
        self.unit = unit
        self.seat = seat
        self.event = event
        self.digest = digest
        self.proof = proof
        self.note = note
    }

    /// The tab-separated row appended to the ledger, with its line break.
    public var row: String { [when, unit, seat, event, digest, proof, note].joined(separator: "\t") + "\n" }
}

/// What the lines read so far say of one unit. `since` is when it last changed hands, `asked`
/// the seat whose question waits on the lead, `closed` how it ended (landed, done, dropped).
public struct VmuxLedgerUnit: Codable, Equatable, Sendable {
    public let name: String
    public var what = ""
    public var asked = ""
    public var since = ""
    public var author = ""
    public var closed = ""
    public var lander = ""
    public var builder = ""
    public var digest = VmuxLedger.none
    public var started = false
    public var checkers: [String] = []
    /// The units this one waits for (`after=` in its spec).
    public var after: [String] = []
    /// Unit clocks from the spec, minutes: `first=` (to its start), `max=` (start to close).
    public var firstLimit: Double?
    public var maxLimit: Double?
    /// When it was first opened and first started (ledger times).
    public var openedAt = ""
    public var startedAt = ""
    /// Each checker's word (`cleared` or `held`) on the staged hash.
    public var verdicts: [String: String] = [:]
    /// The last staged line's proof path and the sha256 `cmux team` recorded of that file
    /// (`sha256=` in its note, gate G1); nil before a staged line or when none was recorded
    /// (a line written by the team scripts). Optional, so an older snapshot still decodes.
    public var proof: String?
    public var proofSHA256: String?

    /// A unit with no line applied yet.
    public init(name: String) {
        self.name = name
    }

    /// The checkers that have not cleared the staged hash, in spec order.
    public var missing: [String] { checkers.filter { verdicts[$0] != "cleared" } }

    /// Whether the staged hash is cleared by every checker and held by none.
    public var clearedHash: Bool { digest != VmuxLedger.none && !verdicts.values.contains("held") && missing.isEmpty }
}

/// Why a ledger file cannot be read.
public struct VmuxLedgerError: Error, Equatable, Sendable, CustomStringConvertible {
    public let description: String
}

/// The replayed ledger of one team: every unit's state, and the rules a new line must meet.
public struct VmuxLedger: Sendable {
    /// Written for a hash, proof or note an event does not have.
    public static let none = "-"
    /// The events, in the order of a unit's life.
    public static let events = ["spec", "start", "staged", "cleared", "held", "landed", "decide", "decided", "dropped"]
    /// Events whose hash field must hold the exact hash.
    static let hashed: Set<String> = ["staged", "cleared", "held", "landed"]
    /// The old name of the lead in the team scripts: never a seat that holds a role.
    static let formerLead = "LEAD"

    /// The configured lead, nil when none: it answers `decide`, may drop any unit, and is the
    /// default lander. Without one, each unit's opener does that for its own unit.
    public let lead: String?
    /// The command the orders name for logging an event (`cmux team ledger`).
    public let command: String
    public private(set) var units: [String: VmuxLedgerUnit] = [:]
    /// Unit names in the order their first line came.
    public private(set) var order: [String] = []

    /// An empty ledger for a team led by `lead`.
    public init(lead: String?, command: String = "cmux team ledger") {
        self.lead = lead
        self.command = command
    }

    /// A ledger restored from stored unit states (the team snapshot): `order` lists the units
    /// in the order their first line came; a name missing from `units` is skipped.
    public init(lead: String?, command: String = "cmux team ledger", units: [String: VmuxLedgerUnit], order: [String]) {
        self.lead = lead
        self.command = command
        self.units = units
        self.order = order.filter { units[$0] != nil }
    }

    // MARK: Reading

    /// The lines of a ledger's text; a stored line without seven fields is an error.
    public static func parse(_ text: String) throws -> [VmuxLedgerLine] {
        var lines: [VmuxLedgerLine] = []
        for (index, row) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if row.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let cells = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cells.count == 7 else {
                throw VmuxLedgerError(description: "ledger line \(index + 1): \(cells.count) fields, not 7")
            }
            lines.append(VmuxLedgerLine(when: cells[0], unit: cells[1], seat: cells[2], event: cells[3], digest: cells[4], proof: cells[5], note: cells[6]))
        }
        return lines
    }

    /// Every unit's state after `lines`, in their order.
    public static func replay(_ lines: [VmuxLedgerLine], lead: String?) -> VmuxLedger {
        var ledger = VmuxLedger(lead: lead)
        for line in lines { _ = ledger.apply(line) }
        return ledger
    }

    // MARK: State

    /// Who answers this unit's questions and lands it by default: the configured lead, else
    /// the seat that opened it.
    public func leadOf(_ unit: VmuxLedgerUnit) -> String { lead ?? unit.author }

    /// The unit's present state: spec, started, staged, held, cleared, decide, or how it closed.
    public func phase(_ unit: VmuxLedgerUnit) -> String {
        if !unit.closed.isEmpty { return unit.closed }
        if !unit.asked.isEmpty, !unit.clearedHash { return "decide" }
        if unit.digest == Self.none { return unit.started ? "started" : "spec" }
        if unit.verdicts.values.contains("held") { return "held" }
        return unit.missing.isEmpty ? "cleared" : "staged"
    }

    /// The seats whose move the unit waits for; nobody once it is closed.
    public func waitsOn(_ unit: VmuxLedgerUnit) -> [String] {
        guard unit.closed.isEmpty else { return [] }
        switch phase(unit) {
        case "decide": return [leadOf(unit)]
        case "staged": return unit.checkers.filter { unit.verdicts[$0] == nil }
        case "cleared": return unit.asked.isEmpty ? [unit.lander] : [unit.lander, leadOf(unit)]
        default: return [unit.builder]
        }
    }

    /// The open units, in ledger order.
    public var openUnits: [VmuxLedgerUnit] { order.compactMap { units[$0] }.filter { $0.closed.isEmpty } }

    /// The units an open unit still waits for: each `after=` unit not landed or done (a
    /// dropped or unknown one waits for ever and is named so). Empty when it may start.
    public func blockers(_ unit: VmuxLedgerUnit) -> [String] {
        unit.after.compactMap { name in
            guard let other = units[name] else { return "\(name) (no such unit)" }
            switch other.closed {
            case "landed", "done": return nil
            case "": return "\(name) (\(phase(other)))"
            default: return "\(name) (\(other.closed))"
            }
        }
    }

    /// Open units nobody started whose `after=` units are all landed or done, in ledger order.
    public var readyUnits: [VmuxLedgerUnit] {
        openUnits.filter { !$0.started && $0.digest == Self.none && blockers($0).isEmpty }
    }

    // MARK: Applying

    /// Advances the line's unit; returns the order owed to each seat it hands to, in order. The
    /// writer of the line is never among them: a seat is not woken by itself.
    public mutating func apply(_ line: VmuxLedgerLine) -> [(seat: String, text: String)] {
        if units[line.unit] == nil { order.append(line.unit) }
        var unit = units[line.unit] ?? VmuxLedgerUnit(name: line.unit)
        let orders: [(seat: String, text: String)]
        switch line.event {
        case "spec": orders = onSpec(&unit, line)
        case "start":
            unit.started = true
            if unit.startedAt.isEmpty { unit.startedAt = line.when }
            orders = []
        case "staged": orders = onStaged(&unit, line)
        case "cleared":
            unit.verdicts[line.seat] = "cleared"
            orders = unit.missing.isEmpty ? full(&unit, when: line.when) : []
        case "held": orders = onHeld(&unit, line)
        case "landed":
            unit.closed = "landed"
            unit.since = line.when
            let said = "unit \(unit.name) landed at \(unit.digest) by \(line.seat)"
            orders = [(unit.builder, said), (leadOf(unit), said)]
        case "decide": orders = onDecide(&unit, line)
        case "decided": orders = onDecided(&unit, line)
        case "dropped": orders = onDropped(&unit, line)
        default: orders = []
        }
        let closedNow = unit.closed == "landed" || unit.closed == "done"
        units[line.unit] = unit
        var all = orders
        if closedNow {
            // Dependents whose last blocker just closed are told they are ready.
            for other in readyUnits where other.after.contains(line.unit) {
                all.append((other.builder, "unit \(other.name) is ready: the units it waits for (\(other.after.joined(separator: ", "))) are closed; take it with \(command) \(other.name) start"))
            }
        }
        var seen: Set<String> = []
        return all.filter { !$0.seat.isEmpty && $0.seat != line.seat && seen.insert($0.seat).inserted }
    }

    /// The words of an event, or where to read them.
    static func reason(_ line: VmuxLedgerLine) -> String {
        line.note != none ? line.note : "see \(line.proof)"
    }

    /// The seats a spec note names and the words that say what the unit is.
    static func roles(_ note: String) -> (seats: [String: String], what: String) {
        var seats: [String: String] = [:]
        var words: [String] = []
        for word in note.split(whereSeparator: \.isWhitespace) {
            let parts = word.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2, ["builder", "checkers", "lander", "after", "first", "max"].contains(parts[0]), !parts[1].isEmpty {
                seats[parts[0]] = parts[1]
            } else {
                words.append(String(word))
            }
        }
        return (seats, words.joined(separator: " "))
    }

    /// The seats of a comma list; `-` and empty name nobody.
    static func names(_ listed: String) -> [String] {
        listed.split(separator: ",", omittingEmptySubsequences: false).map(String.init).filter { !$0.isEmpty && $0 != none }
    }

    /// Opens the unit or changes its seats, and tells whoever now owes a move.
    mutating func onSpec(_ unit: inout VmuxLedgerUnit, _ line: VmuxLedgerLine) -> [(seat: String, text: String)] {
        let (seats, what) = Self.roles(line.note)
        unit.what = what
        unit.builder = seats["builder"] ?? ""
        unit.checkers = Self.names(seats["checkers"] ?? "")
        unit.after = Self.names(seats["after"] ?? "")
        unit.firstLimit = seats["first"].flatMap(Double.init)
        unit.maxLimit = seats["max"].flatMap(Double.init)
        if unit.openedAt.isEmpty { unit.openedAt = line.when }
        unit.lander = Self.names(seats["lander"] ?? lead ?? line.seat).joined()
        unit.author = line.seat
        unit.since = line.when
        unit.verdicts = unit.verdicts.filter { unit.checkers.contains($0.key) }
        if unit.digest != Self.none { return handoff(&unit, when: line.when) }
        let take = "\(command) \(unit.name) start"
        return [(unit.builder, "unit \(unit.name) is opened for you by \(line.seat): \(what.isEmpty ? Self.none : what); take it with \(take), then log staged")]
    }

    /// Takes the new exact hash, voids every earlier verdict, calls the checkers.
    mutating func onStaged(_ unit: inout VmuxLedgerUnit, _ line: VmuxLedgerLine) -> [(seat: String, text: String)] {
        unit.digest = line.digest
        unit.since = line.when
        unit.proof = line.proof == Self.none ? nil : line.proof
        unit.proofSHA256 = Self.proofHash(line.note)
        if unit.startedAt.isEmpty { unit.startedAt = line.when }
        unit.started = true
        unit.verdicts = [:]
        return handoff(&unit, when: line.when)
    }

    /// Records one hold and sends the unit back to its builder.
    func onHeld(_ unit: inout VmuxLedgerUnit, _ line: VmuxLedgerLine) -> [(seat: String, text: String)] {
        unit.verdicts[line.seat] = "held"
        unit.since = line.when
        let again = "\(command) \(unit.name) staged <new hash> <proof>"
        return [(unit.builder, "unit \(unit.name) is held at \(unit.digest) by \(line.seat): \(Self.reason(line)); fix it, then \(again)")]
    }

    /// Hands the unit to the lead with the question.
    func onDecide(_ unit: inout VmuxLedgerUnit, _ line: VmuxLedgerLine) -> [(seat: String, text: String)] {
        unit.asked = line.seat
        unit.since = line.when
        let answer = "\(command) \(unit.name) decided - <proof> \"<answer>\""
        return [(leadOf(unit), "unit \(unit.name) needs your decision, asked by \(line.seat): \(Self.reason(line)); answer with \(answer)")]
    }

    /// Gives the unit back with the lead's answer; a unit that landed meanwhile keeps its time.
    func onDecided(_ unit: inout VmuxLedgerUnit, _ line: VmuxLedgerLine) -> [(seat: String, text: String)] {
        let asker = unit.asked
        unit.asked = ""
        if unit.closed.isEmpty { unit.since = line.when }
        return [(asker, "unit \(unit.name) is decided by \(line.seat): \(Self.reason(line))")]
    }

    /// Closes the unit unlanded and stops whoever was working on it.
    func onDropped(_ unit: inout VmuxLedgerUnit, _ line: VmuxLedgerLine) -> [(seat: String, text: String)] {
        let told = [unit.builder] + waitsOn(unit)
        unit.closed = "dropped"
        unit.since = line.when
        let said = "unit \(unit.name) is dropped by \(line.seat): \(Self.reason(line)); stop work on it"
        return told.map { ($0, said) }
    }

    /// Tells whoever owes the next move on the staged hash.
    func handoff(_ unit: inout VmuxLedgerUnit, when: String) -> [(seat: String, text: String)] {
        guard unit.missing.isEmpty else {
            return unit.checkers.filter { unit.verdicts[$0] == nil }.map { seat in
                (seat, "unit \(unit.name) is staged at \(unit.digest) by \(unit.builder): check this exact hash, then \(command) \(unit.name) cleared \(unit.digest) <proof>, or held with your reason")
            }
        }
        return full(&unit, when: when)
    }

    /// Hands a hash every checker cleared to the lander, or closes a unit that has none.
    func full(_ unit: inout VmuxLedgerUnit, when: String) -> [(seat: String, text: String)] {
        unit.since = when
        let said = "unit \(unit.name) is cleared at \(unit.digest) by every checker (\(unit.checkers.isEmpty ? "none named" : unit.checkers.joined(separator: ", ")))"
        if !unit.lander.isEmpty {
            return [(unit.lander, "\(said): land it, then \(command) \(unit.name) landed \(unit.digest) <proof>")]
        }
        unit.closed = "done"
        return [(unit.builder, "\(said) and closed")]
    }
}
