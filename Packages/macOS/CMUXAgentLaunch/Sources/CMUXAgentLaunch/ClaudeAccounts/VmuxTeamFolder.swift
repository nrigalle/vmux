import Darwin
import Foundation

// Team store (DESIGN.md §1, unit 1): where a team's files live and the one locked way to append
// to them.
//
// Layout. A team with no team file of its own lives in the store, `<root>/<team id>/`, where
// root is `$VMUX_TEAMS_DIR` else `~/.vmux/teams` and the team id is the stable pane id of its
// lead (the pane that ran the first `team open`), which survives the runtime ids Vmux re-mints
// at a restore. Its files sit at the top of that folder:
//   ledger.tsv, seats.tsv     the two append-only logs (VmuxLedger, VmuxTeamSeats)
//   wakes.tsv                 the app's wake log (unit 5)
//   plan.md, plan.log         the lead's plan, and every replaced version
//   snapshot.json             VmuxTeamSnapshot, rewritten at each append
//   cursor/SEAT               the bytes of each log covered by that seat's last digest
//   seats/SEAT/               BRIEF.md, REPORT.md, HANDOFF.md, ORDERS.md, MAILBOX.md
//   team.lock                 the one flock taken around each append and its snapshot
//   ../by-pane/ID             team id, folder, seat, parent of one stable pane id
// A team whose `team.toml` names a folder keeps it, as round 2 did: the same files under its
// `state/`, and its lock is `state/ledger.lock`, the team scripts' own, so the commands and the
// scripts still exclude each other.
// An attached team (`cmux team attach`, VmuxTeamAttach) is a folder team run by its own scripts
// that Vmux was bound to without writing in its folder: its ledger stays the folder's
// `state/ledger.tsv` (read, and appended to only by the verbs a seat runs, under the scripts'
// lock), and every Vmux file (registry, snapshot, wakes, board, cursors, plan log) lives in the
// store folder `<root>/<attach id>/`, whose `attach` file points back to the folder. The attach
// id is a hash of the folder's path, so `at(folder)` finds it with one read, whoever asks.
//
// Costs: an append is O(new bytes + snapshot), a delta read O(new bytes), a pane lookup one
// small read. Only `fsck` replays a log from its first byte.

/// One team's folder and its files.
public struct VmuxTeamFolder: Equatable, Sendable {
    /// Where the logs sit: at the top of a store folder, or under `state/` of a named folder.
    public enum Layout: String, Sendable {
        case store
        case named
        /// A folder team bound by `cmux team attach`: ledger in the folder, Vmux files in the store.
        case attached
    }

    /// The rows one locked append adds to each log, each with its line break.
    public struct Rows: Sendable {
        public var ledger: [String]
        public var seats: [String]

        /// Rows to append; none by default (an update that only refreshes the snapshot).
        public init(ledger: [String] = [], seats: [String] = []) {
            self.ledger = ledger
            self.seats = seats
        }
    }

    /// Why a plan step cannot be ticked.
    public enum PlanError: Error, Equatable {
        case noPlan
        case noSuchStep(Int, steps: Int)
    }

    /// Why the store refused or failed, in words a person can act on.
    public struct StoreError: Error, Equatable, CustomStringConvertible {
        public let description: String

        /// An error with its words.
        public init(description: String) {
            self.description = description
        }
    }

    /// The team folder (seats/, briefs/), absolute.
    public let folder: String
    public let layout: Layout
    /// The store root, which holds `by-pane/`.
    public let root: String
    /// The ledger's configured lead (a team file's `[team] lead`), nil when none: the snapshot
    /// replays with it.
    public var ledgerLead: String?
    /// An attached team's pointer (`<store folder>/attach`): its store folder, team file and
    /// plan file; nil for the other layouts.
    public var attachment: VmuxTeamAttachment?

    /// A team folder with an explicit layout.
    public init(folder: String, layout: Layout, root: String, ledgerLead: String? = nil, attachment: VmuxTeamAttachment? = nil) {
        self.folder = folder
        self.layout = layout
        self.root = root
        self.ledgerLead = ledgerLead
        self.attachment = attachment
    }

    // MARK: Paths

    /// The team id: the store folder's name (its lead's stable pane id, or an attached team's
    /// attach id), else the folder path.
    public var id: String {
        switch layout {
        case .store: return (folder as NSString).lastPathComponent
        case .named: return folder
        case .attached: return ((attachment?.store ?? folder) as NSString).lastPathComponent
        }
    }
    /// The folder of the logs, the snapshot, the lock and the cursors: an attached team's are in
    /// its store folder, never in the team folder.
    public var state: String {
        switch layout {
        case .store: return folder
        case .named: return folder + "/state"
        case .attached: return attachment?.store ?? folder + "/state"
        }
    }
    /// The team scripts' own state folder (their read marks and wake locks); a store team's
    /// state folder plays that part.
    public var scriptsState: String { layout == .store ? folder : folder + "/state" }
    /// The ledger: an attached team's is the folder's own, shared with its scripts.
    public var ledger: String { layout == .attached ? scriptsState + "/ledger.tsv" : state + "/ledger.tsv" }
    public var seats: String { state + "/seats.tsv" }
    public var wakes: String { state + "/wakes.tsv" }
    /// The plan: an attached team's is its team file's `[team] plan`, else the folder's plan.md
    /// when it exists, else plan.md in its store folder (where `team plan set` then writes, so
    /// a plan written through Vmux never lands in the folder unasked). One stat.
    public var plan: String {
        guard layout == .attached else { return state + "/plan.md" }
        if let configured = attachment?.plan, !configured.isEmpty { return configured }
        let own = folder + "/plan.md"
        return FileManager.default.fileExists(atPath: own) ? own : state + "/plan.md"
    }
    public var planLog: String { state + "/plan.log" }
    public var snapshot: String { state + "/snapshot.json" }
    /// The one lock of every append: `team.lock`, or the scripts' `ledger.lock` in a named folder.
    /// An attached team takes the scripts' lock when they made one (never creating it in their
    /// folder), else its store's `team.lock`.
    public var lock: String {
        switch layout {
        case .store: return state + "/team.lock"
        case .named: return state + "/ledger.lock"
        case .attached:
            let scripts = scriptsState + "/ledger.lock"
            return FileManager.default.fileExists(atPath: scripts) ? scripts : state + "/team.lock"
        }
    }
    /// The team file of a named or attached team: the attach pointer's, else `VMUX_TEAM_CONFIG`,
    /// else `team.toml` in the folder; nil for a store team.
    public func teamFile(environment: [String: String]) -> String? {
        switch layout {
        case .store: return nil
        case .attached where attachment?.config.isEmpty == false: return attachment?.config
        default: return environment["VMUX_TEAM_CONFIG"].flatMap { $0.isEmpty ? nil : $0 } ?? folder + "/team.toml"
        }
    }

    /// The bytes of each log a seat's last digest covered.
    public func cursor(_ seat: String) -> String { state + "/cursor/" + seat }
    /// A seat's own folder.
    public func seatFolder(_ seat: String) -> String { folder + "/seats/" + seat }

    // MARK: Finding a team

    /// The store root: `$VMUX_TEAMS_DIR`, else `~/.vmux/teams` (``VmuxTeamStore/standard(environment:)``).
    public static func standardRoot(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        canonical(VmuxTeamStore.standard(environment: environment).root.path)
    }

    /// One spelling for a path, whether it exists yet or not: its deepest existing folder in
    /// Foundation's standard form, then the rest. `standardizingPath` drops a leading `/private`
    /// only for a path that exists, so a team folder about to be made and its existing root
    /// would otherwise be spelled two ways (`/private/tmp/...` and `/tmp/...`). O(path depth).
    public static func canonical(_ path: String) -> String {
        var head = (path as NSString).standardizingPath
        var rest: [String] = []
        while !head.isEmpty, head != "/", !FileManager.default.fileExists(atPath: head) {
            rest.insert((head as NSString).lastPathComponent, at: 0)
            head = (head as NSString).deletingLastPathComponent
        }
        let base = head.isEmpty ? "/" : (head as NSString).standardizingPath
        return rest.reduce(base) { ($0 as NSString).appendingPathComponent($1) }
    }

    /// A stable pane id as a team id and file name: upper case, hex digits and dashes only, at
    /// least one digit; nil for anything else (nothing else can reach a path).
    public static func teamID(stableSurfaceID: String) -> String? {
        let id = stableSurfaceID.uppercased()
        guard id.contains(where: \.isHexDigit), id.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { return nil }
        return id
    }

    /// The store folder of the team `teamID` (paths in ``canonical(_:)`` form).
    public static func store(root: String, teamID: String) -> VmuxTeamFolder {
        let base = canonical(root)
        return VmuxTeamFolder(folder: canonical((base as NSString).appendingPathComponent(teamID)), layout: .store, root: base)
    }

    /// The team at `folder`: a store folder when it lies directly in the root (an attached
    /// team's store folder reads as that team), an attached team when its store folder points
    /// back to it, else a named one. One small read beyond the path work.
    public static func at(_ folder: String, root: String) -> VmuxTeamFolder {
        let path = canonical(folder)
        let base = canonical(root)
        if (path as NSString).deletingLastPathComponent == base {
            if let attachment = VmuxTeamAttachment.read(store: path) { return attached(attachment, root: base) }
            return VmuxTeamFolder(folder: path, layout: .store, root: base)
        }
        let store = (base as NSString).appendingPathComponent(VmuxTeamAttachment.id(folder: path))
        if let attachment = VmuxTeamAttachment.read(store: store), canonical(attachment.folder) == path {
            return attached(attachment, root: base)
        }
        return VmuxTeamFolder(folder: path, layout: .named, root: base)
    }

    /// The attached team a pointer describes.
    static func attached(_ attachment: VmuxTeamAttachment, root: String) -> VmuxTeamFolder {
        VmuxTeamFolder(folder: canonical(attachment.folder), layout: .attached, root: root, ledgerLead: attachment.lead.isEmpty ? nil : attachment.lead, attachment: attachment)
    }

    /// The caller's team when no team file names one: an explicit `--folder`, else the team its
    /// pane belongs to (`by-pane`, by stable id: runtime ids are never used), else the folder its
    /// launch exported (`VMUX_TEAM_FOLDER`), else a new store team keyed by its own pane: the
    /// caller founds it and leads it. Nil outside a Vmux pane with nothing given.
    public static func locate(folderOption: String?, stableSurfaceID: String?, seatFolder: String?, root: String) -> VmuxTeamFolder? {
        if let folderOption { return at(folderOption, root: root) }
        if let stableSurfaceID, let record = paneRecord(root: root, stableSurfaceID: stableSurfaceID) { return at(record.folder, root: root) }
        if let seatFolder { return at(seatFolder, root: root) }
        guard let stableSurfaceID, let id = teamID(stableSurfaceID: stableSurfaceID) else { return nil }
        return store(root: root, teamID: id)
    }

    // MARK: Pane records

    /// One stable pane id's team: its team id, folder, seat name and parent seat.
    public struct PaneRecord: Equatable, Sendable {
        public var teamID: String
        public var folder: String
        public var seat: String
        public var parent: String
    }

    /// The record file of a stable pane id, nil for an id that is not one.
    static func panePath(root: String, stableSurfaceID: String) -> String? {
        teamID(stableSurfaceID: stableSurfaceID).map { (root as NSString).appendingPathComponent("by-pane/" + $0) }
    }

    /// The team a stable pane id belongs to, in one read; nil when it has no record.
    public static func paneRecord(root: String, stableSurfaceID: String) -> PaneRecord? {
        guard let path = panePath(root: root, stableSurfaceID: stableSurfaceID),
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let cells = text.trimmingCharacters(in: .newlines).split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard cells.count >= 4, cells[1].hasPrefix("/") else { return nil }
        return PaneRecord(teamID: cells[0], folder: cells[1], seat: cells[2], parent: cells[3])
    }

    /// Records that a stable pane id is `seat` of this team, opened by `parent`. Atomic.
    public func recordPane(stableSurfaceID: String, seat: String, parent: String) throws {
        guard let path = Self.panePath(root: root, stableSurfaceID: stableSurfaceID) else {
            throw StoreError(description: "'\(stableSurfaceID)' is not a stable pane id")
        }
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data([id, folder, seat, parent].joined(separator: "\t").appending("\n").utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    // MARK: Locked appends

    /// The stored snapshot, nil when absent or unreadable.
    public func readSnapshot() -> VmuxTeamSnapshot? {
        guard let data = FileManager.default.contents(atPath: snapshot) else { return nil }
        return try? JSONDecoder().decode(VmuxTeamSnapshot.self, from: data)
    }

    /// Runs `body` under the team lock on the snapshot caught up with both logs, appends the
    /// rows it returns (one O_APPEND write a log), catches up again over exactly those bytes,
    /// and rewrites the snapshot by atomic rename. A `body` that throws writes nothing. Returns
    /// the new snapshot. O(new bytes + snapshot); the lock is held for that time only.
    /// With `rebuild`, the logs are replayed from their first bytes (`fsck`); the app's
    /// needs-now lines are kept. `needsNow` replaces them (the app's notifier, unit 5).
    @discardableResult
    public func update(rebuild: Bool = false, needsNow: [String]? = nil, _ body: (VmuxTeamSnapshot) throws -> Rows) throws -> VmuxTeamSnapshot {
        try FileManager.default.createDirectory(atPath: state, withIntermediateDirectories: true)
        let descriptor = open(lock, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw StoreError(description: "cannot open the team lock \(lock): \(String(cString: strerror(errno)))") }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { throw StoreError(description: "cannot take the team lock \(lock): \(String(cString: strerror(errno)))") }
        }
        defer { flock(descriptor, LOCK_UN) }
        var empty = VmuxTeamSnapshot(ledgerLead: ledgerLead)
        if rebuild { empty.needsNow = readSnapshot()?.needsNow ?? [] }
        var current = try caughtUp(from: rebuild ? empty : nil)
        let rows = try body(current)
        try Self.append(rows.ledger.joined(), to: ledger)
        try Self.append(rows.seats.joined(), to: seats)
        current = try caughtUp(from: current)
        if let needsNow { current.needsNow = needsNow }
        current.updatedAt = VmuxTeamSeats.stamp()
        try current.encoded().write(to: URL(fileURLWithPath: snapshot), options: .atomic)
        return current
    }

    /// The snapshot caught up with both logs: from `start` (else the stored one when it was
    /// replayed with the same lead and format, else nothing), applying only the bytes past each
    /// cover; a replaced or shortened log is replayed from its first byte. The plan head is read
    /// again (plan.md is small). Call it under the lock.
    func caughtUp(from start: VmuxTeamSnapshot? = nil) throws -> VmuxTeamSnapshot {
        var current = start ?? readSnapshot().flatMap { $0.version == VmuxTeamSnapshot.currentVersion && $0.ledgerLead == ledgerLead ? $0 : nil }
            ?? VmuxTeamSnapshot(ledgerLead: ledgerLead)
        let ledgerTail = try Self.tail(ledger, from: current.ledgerCover)
        if ledgerTail.restarted { current.resetLedger() }
        do {
            current.apply(ledgerLines: try VmuxLedger.parse(ledgerTail.text))
        } catch {
            throw StoreError(description: "\(ledger): \(error)")
        }
        current.ledgerCover = ledgerTail.cover
        let seatsTail = try Self.tail(seats, from: current.seatsCover)
        if seatsTail.restarted { current.resetSeats() }
        current.apply(seatRows: Substring(seatsTail.text))
        current.seatsCover = seatsTail.cover
        current.plan = (try? String(contentsOfFile: plan, encoding: .utf8)).flatMap(VmuxTeamPlanHead.parse)
        return current
    }

    /// Rebuilds the snapshot from both logs' first bytes (`team fsck`); returns whether the
    /// stored one differed in any unit, seat, lead or plan. O(logs).
    public func fsck() throws -> (snapshot: VmuxTeamSnapshot, differed: Bool) {
        let before = readSnapshot()
        let rebuilt = try update(rebuild: true) { _ in Rows() }
        let same = before.map { $0.units == rebuilt.units && $0.closed == rebuilt.closed && $0.seats == rebuilt.seats && $0.lead == rebuilt.lead && $0.plan == rebuilt.plan } ?? false
        return (rebuilt, !same)
    }

    /// One O_APPEND write of `text` (nothing for empty text), creating the file. Every writer
    /// of these logs appends whole lines in one write, so none splits another's line.
    static func append(_ text: String, to path: String) throws {
        guard !text.isEmpty else { return }
        let descriptor = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw StoreError(description: "cannot open \(path): \(String(cString: strerror(errno)))") }
        defer { close(descriptor) }
        let bytes = Array(text.utf8)
        var written = 0
        while written < bytes.count {
            let count = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress! + written, bytes.count - written) }
            if count < 0 {
                if errno == EINTR { continue }
                throw StoreError(description: "cannot write \(path): \(String(cString: strerror(errno)))")
            }
            written += count
        }
    }

    // MARK: Delta reads

    /// The complete lines of a log past `cover`: their text, the new cover (just after the last
    /// complete line; a partial last line is left for the next read), the bytes read, and
    /// whether the read restarted at the first byte (another file, or a shorter one). A missing
    /// log has no lines. O(bytes past the cover): one seek, one read.
    static func tail(_ path: String, from cover: VmuxTeamCover) throws -> (text: String, cover: VmuxTeamCover, bytesRead: Int, restarted: Bool) {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            guard errno == ENOENT else { throw StoreError(description: "cannot read \(path): \(String(cString: strerror(errno)))") }
            return ("", VmuxTeamCover(), 0, cover.offset > 0)
        }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw StoreError(description: "cannot stat \(path)") }
        let inode = UInt64(info.st_ino)
        let size = Int(info.st_size)
        let start = cover.inode == inode && cover.offset <= size ? cover.offset : 0
        let wanted = size - start
        var bytes = [UInt8](repeating: 0, count: wanted)
        var read = 0
        while read < wanted {
            let count = bytes.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress! + read, wanted - read, off_t(start + read)) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            read += count
        }
        let complete = bytes[..<read].lastIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? 0
        let text = String(decoding: bytes[..<complete], as: UTF8.self)
        return (text, VmuxTeamCover(inode: inode, offset: start + complete), read, start != cover.offset)
    }

    /// The bytes of a seat's last digest: its cursor file, else nothing covered.
    public func readCursor(seat: String) -> VmuxTeamCursor {
        guard VmuxLedger.isSeatName(seat), let text = try? String(contentsOfFile: cursor(seat), encoding: .utf8) else { return VmuxTeamCursor() }
        var result = VmuxTeamCursor()
        for row in text.split(separator: "\n") {
            let cells = row.split(separator: "\t")
            guard cells.count == 3, let inode = UInt64(cells[1]), let offset = Int(cells[2]) else { continue }
            if cells[0] == "ledger" { result.ledger = VmuxTeamCover(inode: inode, offset: offset) }
            if cells[0] == "seats" { result.seats = VmuxTeamCover(inode: inode, offset: offset) }
        }
        return result
    }

    /// Stores a seat's cursor (after its digest was delivered). Atomic.
    public func saveCursor(_ value: VmuxTeamCursor, seat: String) throws {
        guard VmuxLedger.isSeatName(seat) else { throw StoreError(description: "'\(seat)' is not a seat name") }
        try FileManager.default.createDirectory(atPath: state + "/cursor", withIntermediateDirectories: true)
        let text = "ledger\t\(value.ledger.inode)\t\(value.ledger.offset)\nseats\t\(value.seats.inode)\t\(value.seats.offset)\n"
        try Data(text.utf8).write(to: URL(fileURLWithPath: cursor(seat)), options: .atomic)
    }

    /// What both logs gained since `cursor`: new ledger lines, new registry rows, the cursor
    /// that covers them, and the bytes read. O(new bytes), whatever the logs' length.
    public func delta(since cursor: VmuxTeamCursor) throws -> VmuxTeamDelta {
        let ledgerTail = try Self.tail(ledger, from: cursor.ledger)
        let seatsTail = try Self.tail(seats, from: cursor.seats)
        let lines: [VmuxLedgerLine]
        do { lines = try VmuxLedger.parse(ledgerTail.text) } catch { throw StoreError(description: "\(ledger): \(error)") }
        return VmuxTeamDelta(ledgerLines: lines, seatRows: seatsTail.text.split(separator: "\n").map(String.init),
                             cursor: VmuxTeamCursor(ledger: ledgerTail.cover, seats: seatsTail.cover), bytesRead: ledgerTail.bytesRead + seatsTail.bytesRead)
    }

    // MARK: Plan

    /// Replaces the plan: the old text goes to plan.log under a dated line, the new one to
    /// plan.md by atomic rename, and the snapshot takes its head. Under the team lock.
    public func setPlan(_ text: String, when: String) throws {
        try update { _ in
            if let old = try? String(contentsOfFile: plan, encoding: .utf8), !old.isEmpty {
                try Self.append("--- replaced at \(when)\n" + old + (old.hasSuffix("\n") ? "" : "\n"), to: planLog)
            }
            try Data(text.utf8).write(to: URL(fileURLWithPath: plan), options: .atomic)
            return Rows()
        }
    }

    /// Ticks step `step` (from 1) of the plan and returns the new head. Under the team lock.
    @discardableResult
    public func tickPlan(step: Int) throws -> VmuxTeamPlanHead? {
        try update { _ in
            guard let text = try? String(contentsOfFile: plan, encoding: .utf8) else { throw PlanError.noPlan }
            var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let indices = lines.indices.filter { VmuxTeamPlanHead.stepMark(Substring(lines[$0])) != nil }
            guard step >= 1, step <= indices.count else { throw PlanError.noSuchStep(step, steps: indices.count) }
            let index = indices[step - 1]
            if let range = lines[index].range(of: "- [ ]") { lines[index].replaceSubrange(range, with: "- [x]") }
            try Data(lines.joined(separator: "\n").utf8).write(to: URL(fileURLWithPath: plan), options: .atomic)
            return Rows()
        }.plan
    }

    // MARK: Lead and automatic unit

    /// Makes the caller the team's lead when it has none: one `lead` row (its pane's ids, kind),
    /// its seat folder, its pane record. The lead's name is the caller's seat name, else
    /// `LEAD`. A team that has a lead keeps it. Returns the lead's name.
    @discardableResult
    public func found(caller: String?, stableSurfaceID: String, workspaceID: String, surfaceID: String, when: String, kind: String = VmuxLedger.none) throws -> String {
        var name = caller.flatMap { VmuxLedger.isSeatName($0) ? $0 : nil } ?? "LEAD"
        var created = false
        try update { snapshot in
            if let lead = snapshot.lead {
                name = lead.seat
                return Rows()
            }
            created = true
            var lead = VmuxTeamSeat(seat: name, workspaceID: workspaceID, surfaceID: surfaceID, surfaceRef: VmuxLedger.none, stableSurfaceID: stableSurfaceID,
                                    role: "lead", model: VmuxLedger.none, account: VmuxLedger.none, session: VmuxLedger.none, openedAt: when)
            lead.kind = kind
            return Rows(seats: [lead.row(event: "lead", when: when)])
        }
        try FileManager.default.createDirectory(atPath: seatFolder(name), withIntermediateDirectories: true)
        // Only the pane that founded the team is recorded as its lead: a helper calling this on
        // a team that has one must never be recorded under the lead's name.
        if created { try recordPane(stableSurfaceID: stableSurfaceID, seat: name, parent: VmuxLedger.none) }
        return name
    }

    /// The task words of a brief: its first non-empty line without heading marks, at most 60
    /// characters.
    public static func task(fromBrief text: String) -> String {
        let first = text.split(separator: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let words = first.drop { $0 == "#" || $0 == " " }
        return String(words.prefix(60)).trimmingCharacters(in: .whitespaces)
    }

    /// The spec line of a new seat's automatic unit: named after the seat (lower case), built by
    /// it, checked by the caller (its parent), no lander (it closes once cleared), then the task
    /// words (`=` written `:`, so no word reads as a role). Nil with the reason when a unit of
    /// that name exists (the seat keeps it) or the rules refuse the line.
    public static func automaticUnit(seat: String, caller: String, task: String, when: String, ledger: VmuxLedger) -> (line: VmuxLedgerLine?, why: String?) {
        let name = seat.lowercased()
        if let unit = ledger.units[name] { return (nil, "unit \(name) exists (\(ledger.phase(unit)))") }
        let words = task.replacingOccurrences(of: "=", with: ":").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let note = "builder=\(seat) checkers=\(caller) lander=-" + (words.isEmpty ? "" : " " + words)
        let line = VmuxLedgerLine(when: when, unit: name, seat: caller, event: "spec", digest: VmuxLedger.none, proof: VmuxLedger.none, note: note)
        if let flaw = ledger.refusal(line) { return (nil, flaw) }
        return (line, nil)
    }
}

/// The bytes of each log a seat has been told about.
public struct VmuxTeamCursor: Equatable, Sendable {
    public var ledger: VmuxTeamCover
    public var seats: VmuxTeamCover

    /// A cursor over both logs; the default covers nothing.
    public init(ledger: VmuxTeamCover = VmuxTeamCover(), seats: VmuxTeamCover = VmuxTeamCover()) {
        self.ledger = ledger
        self.seats = seats
    }
}

/// What the logs gained since a cursor.
public struct VmuxTeamDelta: Sendable {
    public var ledgerLines: [VmuxLedgerLine]
    public var seatRows: [String]
    /// The cursor that covers these lines; save it once they were delivered.
    public var cursor: VmuxTeamCursor
    /// Bytes read from disk: the new bytes, never the whole log.
    public var bytesRead: Int
}
