import Foundation

// Team commands (6 Dec 2026): what a new ledger line must meet before it is appended, as in
// the team scripts' `ledger_state.refusal`. The first flaw is named; nothing is written then.
// Each check is O(1) except a spec's seat names and a verdict's checker list, O(seats).

extension VmuxLedger {
    /// The first thing wrong with a new line, or nil when it may be appended.
    public func refusal(_ line: VmuxLedgerLine) -> String? {
        if let flaw = shapeFlaws(line).first { return flaw }
        let unit = units[line.unit]
        if line.event == "spec" { return specFlaws(unit, line).first }
        guard let unit else {
            return "unit \(line.unit) has no spec line: open it with \(command) \(line.unit) spec - <proof> '<seats>'"
        }
        // A closed unit takes no line but the lead's answer to a question still open.
        if !unit.closed.isEmpty, !(line.event == "decided" && !unit.asked.isEmpty) {
            return "unit \(unit.name) is closed (\(unit.closed) at \(unit.since))"
        }
        switch line.event {
        case "start": return builderFlaw(unit, line) ?? blockers(unit).first.map { "unit \(unit.name) waits for \($0): start it once that unit landed or is done" }
        case "staged": return builderFlaw(unit, line) ?? baseFlaw(unit, line)
        case "cleared", "held": return verdictFlaws(unit, line).first
        case "landed": return landedFlaws(unit, line).first
        case "decide": return decideFlaws(unit, line).first
        case "decided": return decidedFlaws(unit, line).first
        default: return droppedFlaws(unit, line).first
        }
    }

    /// The seats a spec line hands the unit to: its builder, its checkers and its lander (the
    /// lead, else the spec's author, when it names none). The CLI checks each can be told
    /// (TEAM-REVIEW finding 6: a unit handed to a closed or folderless seat moves for no one).
    public func specSeats(_ line: VmuxLedgerLine) -> [String] {
        let seats = Self.roles(line.note).seats
        let named = [seats["builder"] ?? ""] + Self.names(seats["checkers"] ?? "") + Self.names(seats["lander"] ?? lead ?? line.seat)
        var unique: [String] = []
        for name in named where !name.isEmpty && name != Self.none && !unique.contains(name) { unique.append(name) }
        return unique
    }

    // MARK: Field shapes (no regex: each is a plain character test)

    /// A seat name: an upper-case letter, then upper-case letters, digits and `-`.
    public static func isSeatName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, ("A"..."Z").contains(first) else { return false }
        return name.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }

    /// A hash as written in the ledger: 7 to 64 lower-case hex digits.
    public static func isHash(_ text: String, min: Int = 7) -> Bool {
        (min...64).contains(text.count) && text.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// A unit name: a letter or digit, then letters, digits and `. _ + -`.
    static func isUnitName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, first.isASCII, CharacterSet.alphanumerics.contains(first) else { return false }
        return name.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._+-".unicodeScalars.contains($0)) }
    }

    /// Whether the note names the tree the hash was made on: `base=<12 to 64 hex>` as a word.
    static func namesBase(_ note: String) -> Bool {
        let scalars = Array(note.unicodeScalars)
        let word: (Unicode.Scalar) -> Bool = { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_") }
        let key = Array("base=".unicodeScalars)
        var index = 0
        while index + key.count <= scalars.count {
            defer { index += 1 }
            guard Array(scalars[index..<index + key.count]) == key, index == 0 || !word(scalars[index - 1]) else { continue }
            var end = index + key.count
            while end < scalars.count, ("0"..."9").contains(scalars[end]) || ("a"..."f").contains(scalars[end]) { end += 1 }
            let length = end - index - key.count
            if (12...64).contains(length), end == scalars.count || !word(scalars[end]) { return true }
        }
        return false
    }

    /// ` (the lead is X)` after a refusal that names seats, when a lead is configured.
    var leadNote: String { lead.map { " (the lead is \($0))" } ?? "" }

    /// A name that can hold a role: a seat name, never the scripts' former lead name.
    func isSeat(_ name: String) -> Bool {
        Self.isSeatName(name) && (name != Self.formerLead || lead == nil || lead == Self.formerLead)
    }

    /// What is malformed in the line's own fields.
    func shapeFlaws(_ line: VmuxLedgerLine) -> [String] {
        var flaws: [String] = []
        if !Self.events.contains(line.event) { flaws.append("unknown event '\(line.event)': one of \(Self.events.joined(separator: ", "))") }
        if !Self.isUnitName(line.unit) { flaws.append("unit '\(line.unit)' is not one word of letters, digits and . _ + -") }
        if !isSeat(line.seat) { flaws.append("'\(line.seat)' is not a seat that writes events\(leadNote)") }
        let fields = [line.when, line.unit, line.seat, line.event, line.digest, line.proof, line.note]
        if fields.contains(where: { $0.contains("\t") || $0.contains("\n") || $0.contains("\r") }) {
            flaws.append("a field holds a tab or a line break: one line, seven fields")
        }
        if line.proof.isEmpty || line.note.isEmpty { flaws.append("an empty proof or note is written -") }
        if Self.hashed.contains(line.event), !Self.isHash(line.digest) {
            flaws.append("\(line.event) needs the exact hash (7 to 64 hex digits, lower case)")
        } else if line.digest != Self.none, !Self.isHash(line.digest) {
            flaws.append("hash '\(line.digest)' is not 7 to 64 hex digits in lower case, or -")
        }
        return flaws
    }

    /// What stops a spec from opening its unit or changing its seats.
    func specFlaws(_ unit: VmuxLedgerUnit?, _ line: VmuxLedgerLine) -> [String] {
        var flaws: [String] = []
        if let unit, !unit.closed.isEmpty { flaws.append("unit \(unit.name) is closed (\(unit.closed) at \(unit.since))") }
        let seats = Self.roles(line.note).seats
        guard let builder = seats["builder"], let listed = seats["checkers"] else {
            return flaws + ["spec needs builder=<SEAT> and checkers=<SEAT,SEAT or -> in its note"]
        }
        let checkers = Self.names(listed)
        let lander = Self.names(seats["lander"] ?? lead ?? line.seat)
        for name in [builder] + checkers + lander where !isSeat(name) {
            flaws.append("'\(name)' in the spec is not a seat\(leadNote)")
        }
        if checkers.contains(builder) { flaws.append("\(builder) cannot check its own unit") }
        let after = Self.names(seats["after"] ?? "")
        for name in after where name == line.unit || !Self.isUnitName(name) {
            flaws.append("after=\(name): a unit waits only for other units")
        }
        if let loop = cycle(from: line.unit, after: after) {
            flaws.append("after= makes a cycle \(loop.joined(separator: " -> ")): no unit of it could ever start")
        }
        if lander.count > 1 || (checkers.isEmpty && lander.isEmpty) {
            flaws.append("a unit has one lander at most, and a checker or a lander to close it")
        }
        return flaws
    }

    /// The cycle a unit's new `after=` list would close through the open units' own `after=`
    /// (`u2 -> u1 -> u2`), or nil. A closed unit ends a chain (it no longer blocks), as does an
    /// unknown name. TEAM-REVIEW finding 6: two specs naming each other were both accepted and
    /// neither unit could ever start. Depth-first, each unit once: O(units + after names).
    func cycle(from unit: String, after: [String]) -> [String]? {
        var seen: Set<String> = []
        func walk(_ path: [String]) -> [String]? {
            guard let last = path.last else { return nil }
            let next = last == unit ? after : (units[last].map { $0.closed.isEmpty ? $0.after : [] } ?? [])
            for name in next where name != last {
                if name == unit { return path + [name] }
                guard seen.insert(name).inserted else { continue }
                if let found = walk(path + [name]) { return found }
            }
            return nil
        }
        return walk([unit])
    }

    /// Why the line's hash is not the unit's staged hash; nil when it is (one may be shorter).
    func hashFlaw(_ unit: VmuxLedgerUnit, _ line: VmuxLedgerLine) -> String? {
        if unit.digest == Self.none { return "unit \(unit.name) has no staged hash yet" }
        if unit.digest.hasPrefix(line.digest) || line.digest.hasPrefix(unit.digest) { return nil }
        return "unit \(unit.name) is staged at \(unit.digest), not \(line.digest)"
    }

    /// Why this seat cannot start or stage the unit.
    func builderFlaw(_ unit: VmuxLedgerUnit, _ line: VmuxLedgerLine) -> String? {
        line.seat == unit.builder ? nil : "unit \(unit.name) is built by \(unit.builder), not \(line.seat)"
    }

    /// A hash the lead lands names the tree it was made on (`base=` in the note); a unit with
    /// another lander or none stages without one.
    func baseFlaw(_ unit: VmuxLedgerUnit, _ line: VmuxLedgerLine) -> String? {
        guard let lead, unit.lander == lead, !Self.namesBase(line.note) else { return nil }
        return "a hash \(lead) lands names the tree it was made on: the note starts base=<tree hash, 12 to 64 hex>, as in \(command) \(unit.name) staged <hash> <proof> 'base=<tree hash>; <what it is>'"
    }

    /// Why this seat cannot clear or hold the given hash.
    func verdictFlaws(_ unit: VmuxLedgerUnit, _ line: VmuxLedgerLine) -> [String] {
        var flaws: [String] = []
        if !unit.checkers.contains(line.seat) {
            flaws.append("\(line.seat) is not a checker of unit \(unit.name) (checkers: \(unit.checkers.isEmpty ? "none" : unit.checkers.joined(separator: ", ")))")
        }
        if let flaw = hashFlaw(unit, line) { flaws.append("\(flaw): a verdict is on the staged hash") }
        if line.event == "held", line.note == Self.none, line.proof == Self.none { flaws.append("held needs its reason: a proof path or a note") }
        return flaws
    }

    /// Why this seat cannot land the given hash.
    func landedFlaws(_ unit: VmuxLedgerUnit, _ line: VmuxLedgerLine) -> [String] {
        var flaws: [String] = []
        if line.seat != unit.lander {
            flaws.append("unit \(unit.name) is landed by \(unit.lander.isEmpty ? "nobody (it closes when its checkers clear it)" : unit.lander), not \(line.seat)")
        }
        if let flaw = hashFlaw(unit, line) {
            flaws.append(flaw)
        } else if !unit.missing.isEmpty {
            flaws.append("unit \(unit.name) at \(unit.digest) is not cleared by \(unit.missing.joined(separator: ", "))")
        }
        return flaws
    }

    /// Why this question cannot be handed to the lead.
    func decideFlaws(_ unit: VmuxLedgerUnit, _ line: VmuxLedgerLine) -> [String] {
        var flaws: [String] = []
        if !unit.asked.isEmpty { flaws.append("unit \(unit.name) already waits on \(leadOf(unit)) (asked by \(unit.asked) at \(unit.since))") }
        if line.note == Self.none, line.proof == Self.none { flaws.append("decide needs its question: a note or a proof path") }
        return flaws
    }

    /// Why this line cannot answer the unit's question.
    func decidedFlaws(_ unit: VmuxLedgerUnit, _ line: VmuxLedgerLine) -> [String] {
        var flaws: [String] = []
        if line.seat != leadOf(unit) { flaws.append("only \(leadOf(unit)) writes decided") }
        if unit.asked.isEmpty { flaws.append("unit \(unit.name) has no open question") }
        if line.note == Self.none, line.proof == Self.none { flaws.append("decided needs its answer: a note or a proof path") }
        return flaws
    }

    /// Why this seat cannot drop the unit.
    func droppedFlaws(_ unit: VmuxLedgerUnit, _ line: VmuxLedgerLine) -> [String] {
        var flaws: [String] = []
        if line.seat != lead, line.seat != unit.author {
            let by = lead.map { "\($0) or by \(unit.author) who opened it" } ?? "\(unit.author) who opened it"
            flaws.append("unit \(unit.name) is dropped by \(by), not \(line.seat)")
        }
        if line.note == Self.none { flaws.append("dropped needs its reason in the note") }
        return flaws
    }
}
