import Darwin
import Foundation

// Lead notifier (DESIGN.md §1 App 2, §3 G5, §4 unit 5): the wake rule and its log.
//
// Rule G5. A fact (VmuxTeamSeatState.swift) has a key `seat|kind|id`. A new waking key joins its
// recipient's batch; 20 s after the batch opened, every key due for that recipient goes out in
// ONE digest (one message, one wake: 16 facts at once are one wake). While the fact holds and
// nobody acked it, the key is due again 10 min and 30 min after its first wake, then the board
// only: a fact held 1 h is 3 wakes. Ack = the recipient answered or sent to the seat, moved the
// unit, or ran `cmux team ack KEY`. A riding kind (started, ready) joins the next digest once and
// never wakes. A fact that stops holding is forgotten: if it comes back it is new.
//
// Time is awake time (`VmuxTeamAwakeClock`, CLOCK_UPTIME_RAW: it stops while the Mac sleeps), so
// a night of sleep is no 10-minute repeat. Its value is kept in each wakes.tsv line, so an app
// restart resumes the clock where the log left it instead of waking everything again.
//
// wakes.tsv (one per team, append-only, whole lines in one O_APPEND write; the app writes sent,
// failed and rode lines, `cmux team ack` writes acked lines):
//   time (UTC)  key  to  kind  state (sent|acked|failed|rode)  tries  awake seconds (or -)

/// One wakes.tsv line.
public struct VmuxTeamWakeLine: Equatable, Sendable {
    public var time: String
    public var key: String
    public var to: String
    public var kind: String
    public var state: String
    public var tries: Int
    /// The awake clock when written; nil for a line written outside the app (`ack`).
    public var awake: Double?

    /// A line from explicit values.
    public init(time: String, key: String, to: String, kind: String, state: String, tries: Int, awake: Double?) {
        self.time = time
        self.key = key
        self.to = to
        self.kind = kind
        self.state = state
        self.tries = tries
        self.awake = awake
    }

    /// The line as stored, with its line break. Tabs and breaks inside a cell become spaces.
    public var row: String {
        let clean = { (text: String) in text.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
        let awakeCell = awake.map { String(format: "%.1f", $0) } ?? VmuxLedger.none
        return [time, clean(key), clean(to), kind, state, String(tries), awakeCell].joined(separator: "\t") + "\n"
    }

    /// The lines of a wakes.tsv text; malformed lines are skipped. O(text).
    public static func parse(_ text: String) -> [VmuxTeamWakeLine] {
        text.split(separator: "\n").compactMap { row in
            let cells = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cells.count >= 7, let tries = Int(cells[5]) else { return nil }
            return VmuxTeamWakeLine(time: cells[0], key: cells[1], to: cells[2], kind: cells[3], state: cells[4], tries: tries, awake: Double(cells[6]))
        }
    }

    /// Appends lines to a wakes.tsv in one O_APPEND write (no lock: whole lines never split).
    public static func append(_ lines: [VmuxTeamWakeLine], to path: String) throws {
        try VmuxTeamFolder.append(lines.map(\.row).joined(), to: path)
    }

    /// Appends text made of whole lines in one O_APPEND write (mem-trend.tsv uses it too).
    public static func appendText(_ text: String, to path: String) throws {
        try VmuxTeamFolder.append(text, to: path)
    }

    /// The complete lines of a wakes.tsv past `cover`, and the new cover. O(new bytes).
    public static func read(_ path: String, from cover: VmuxTeamCover) throws -> (lines: [VmuxTeamWakeLine], cover: VmuxTeamCover, restarted: Bool) {
        let tail = try VmuxTeamFolder.tail(path, from: cover)
        return (parse(tail.text), tail.cover, tail.restarted)
    }
}

/// Seconds awake: advanced by CLOCK_UPTIME_RAW, which stops while the Mac sleeps. A reading
/// that goes back (a reboot) adds nothing.
public struct VmuxTeamAwakeClock: Sendable {
    public private(set) var awake: Double
    private var lastUptime: Double?

    /// A clock that resumes at `awake` seconds (the largest a team's wakes.tsv holds).
    public init(resumeAt awake: Double = 0) {
        self.awake = awake
    }

    /// Advances by the uptime since the last reading and returns the awake seconds.
    @discardableResult
    public mutating func advance(uptime: Double) -> Double {
        if let lastUptime { awake += max(0, uptime - lastUptime) }
        lastUptime = uptime
        return awake
    }

    /// This process's CLOCK_UPTIME_RAW, seconds (stops in sleep).
    public static func uptime() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
    }
}

/// The wake rule of one team, fed the current facts at each tick. Pure: the caller posts the
/// digests and appends the lines it returns.
public struct VmuxTeamNotifier: Sendable {
    /// Seconds a batch stays open before its digest goes out.
    public static let batchWindow: Double = 20
    /// Awake seconds after the first wake at which an unacked key is due again.
    public static let repeats: [Double] = [600, 1_800]

    /// What one key was told.
    struct Told: Equatable, Sendable {
        var firstSeen: Double
        var wakes = 0
        var firstWake: Double?
        var firstWakeWall: Double?
        var acked = false
        var rode = false
    }

    /// One digest to post: its recipient, the waking facts and the riding ones.
    public struct Digest: Equatable, Sendable {
        public var to: String
        public var needs: [VmuxTeamFact]
        public var riding: [VmuxTeamFact]
    }

    /// What a tick decided: digests to post, lines to append.
    public struct Step: Equatable, Sendable {
        public var digests: [Digest] = []
        public var lines: [VmuxTeamWakeLine] = []
    }

    var told: [String: Told] = [:]
    /// Recipient to the awake time its open batch started.
    var batches: [String: Double] = [:]
    /// The largest awake value of the lines read: where a restarted clock resumes.
    public private(set) var lastAwake: Double = 0

    /// An empty notifier.
    public init() {}

    /// Merges lines read from wakes.tsv (the app's own and `ack`'s). Idempotent: reading a line
    /// twice changes nothing. O(lines).
    public mutating func absorb(_ lines: [VmuxTeamWakeLine]) {
        for line in lines {
            let awake = line.awake ?? lastAwake
            lastAwake = max(lastAwake, awake)
            var entry = told[line.key] ?? Told(firstSeen: awake)
            switch line.state {
            case "sent", "failed":
                entry.wakes = max(entry.wakes, line.tries)
                if entry.firstWake == nil {
                    entry.firstWake = awake
                    entry.firstWakeWall = VmuxTeamSeats.epoch(line.time)
                }
            case "acked": entry.acked = true
            case "rode": entry.rode = true
            default: continue
            }
            told[line.key] = entry
        }
    }

    /// Whether a key was acked (a line of state acked, or an answer after its first wake).
    public func isAcked(_ key: String) -> Bool { told[key]?.acked ?? false }

    /// How many times a key woke its recipient.
    public func wakes(_ key: String) -> Int { told[key]?.wakes ?? 0 }

    /// One tick: forget facts that ended, ack the answered ones, and send each recipient's due
    /// keys once its batch is 20 s old. `now` is awake seconds, `wall` epoch seconds (stamps
    /// only). O(facts).
    public mutating func step(facts: [VmuxTeamFact], now: Double, wall: Double) -> Step {
        var result = Step()
        let time = VmuxTeamSeats.stamp(Date(timeIntervalSince1970: wall))
        let current = Set(facts.map(\.key))
        for key in told.keys where !current.contains(key) { told[key] = nil }
        func line(_ fact: VmuxTeamFact, _ state: String, _ tries: Int) -> VmuxTeamWakeLine {
            VmuxTeamWakeLine(time: time, key: fact.key, to: fact.to ?? VmuxLedger.none, kind: fact.kind, state: state, tries: tries, awake: now)
        }
        var due: [String: [VmuxTeamFact]] = [:]
        var riding: [String: [VmuxTeamFact]] = [:]
        for fact in facts.sorted(by: { ($0.since, $0.key) < ($1.since, $1.key) }) {
            var entry = told[fact.key] ?? Told(firstSeen: now)
            if fact.wakes, fact.preWoken, entry.wakes == 0 {
                // Its first wake was the ask or the ledger hand-off itself.
                entry.wakes = 1
                entry.firstWake = now
                entry.firstWakeWall = fact.since
                result.lines.append(line(fact, "sent", 1))
            }
            if fact.wakes, !entry.acked, let first = entry.firstWakeWall, let answered = fact.answeredAt, answered >= first {
                entry.acked = true
                result.lines.append(line(fact, "acked", entry.wakes))
            }
            told[fact.key] = entry
            guard let to = fact.to else { continue }
            if fact.wakes {
                if !entry.acked, Self.isDue(entry, delay: fact.delay, now: now) { due[to, default: []].append(fact) }
            } else if !entry.rode {
                riding[to, default: []].append(fact)
            }
        }
        for to in batches.keys where due[to] == nil { batches[to] = nil }
        for to in due.keys.sorted() {
            let opened = batches[to] ?? now
            batches[to] = opened
            guard now - opened >= Self.batchWindow, let needs = due[to] else { continue }
            batches[to] = nil
            for fact in needs {
                var entry = told[fact.key] ?? Told(firstSeen: now)
                entry.wakes += 1
                if entry.firstWake == nil {
                    entry.firstWake = now
                    entry.firstWakeWall = wall
                }
                told[fact.key] = entry
                result.lines.append(line(fact, "sent", entry.wakes))
            }
            let rides = riding[to] ?? []
            for fact in rides {
                told[fact.key]?.rode = true
                result.lines.append(line(fact, "rode", 0))
            }
            result.digests.append(Digest(to: to, needs: needs, riding: rides))
        }
        lastAwake = max(lastAwake, now)
        return result
    }

    /// Whether an unacked waking key is due: first after `delay` awake seconds held, then 10 and
    /// 30 min after its first wake; never past the third.
    static func isDue(_ entry: Told, delay: Double, now: Double) -> Bool {
        switch entry.wakes {
        case 0: return now - entry.firstSeen >= delay
        case 1...repeats.count:
            guard let first = entry.firstWake else { return false }
            return now - first >= repeats[entry.wakes - 1]
        default: return false
        }
    }
}
