import CryptoKit
import Foundation

// `cmux team attach` (7 Dec 2026): binds a folder team that runs on its own scripts (team.toml,
// state/ledger.tsv, seats/<SEAT>/MAILBOX.md, seat panes titled with their seat names in the
// workspace named by `[team] name`) to the team mechanism, with no seat restarted and nothing
// written in its folder. After it, the app's center classifies every seat, the lead gets its
// digests, the hooks give the plan line, and new mailbox lines reach Claude seats through the
// message journal (VmuxTeamMailRelay).
//
// What it writes, all under the store root (`~/.vmux/teams`, `VMUX_TEAMS_DIR` for tests):
//   <attach id>/attach        the pointer: folder, team file, the ledger's lead, plan file
//   <attach id>/seats.tsv     the registry: one `lead` row, one `open` row per seat pane
//   <attach id>/snapshot.json the store's snapshot over the folder's ledger and this registry
//   <attach id>/attach-panes  every by-pane record this attach wrote, and the record it replaced
//   by-pane/<stable id>       attach id, folder, seat, parent of each mapped pane
// The attach id is a hash of the folder's canonical path, so a second attach finds the same
// store folder and writes only what changed. `detach` restores the root exactly: records it
// wrote removed (or the replaced ones put back), the store folder deleted, and the folders it
// created removed again when empty.
//
// Panes are mapped the way the folder scripts find them (scripts/find_pane.py, pane_of_seat.py,
// notify_due.py, idle_watch.sh): terminal panes of the workspaces whose title is exactly the
// team's name, whose tab title is a seat name, appears once, is not matched by `[seats] ignore`,
// and has a seat folder. The lead is the pane titled `[team] lead` (or the `--lead` given).
// Pure planning here (O(panes)); the file work is in `apply` and `detach`.

/// An attached team's pointer, `<store folder>/attach`: one `key<TAB>value` line a field.
public struct VmuxTeamAttachment: Equatable, Sendable {
    /// The attached team's store folder (holds this pointer and every Vmux file of the team).
    public var store: String
    /// The team folder, absolute.
    public var folder: String
    /// The team file (`team.toml`), absolute.
    public var config: String
    /// The team's lead: `--lead` when given (a team whose lead seat was renamed, as LEAD-2 of a
    /// team file that still says LEAD), else `[team] lead`. The store reads the ledger with it
    /// and the center sends the lead's digests to it, so both name the pane attach mapped.
    public var lead: String
    /// The plan file the team file names (`[team] plan`), absolute; empty when none.
    public var plan: String
    /// Folders this attach created (the store root, `by-pane/`), removed again by detach when empty.
    public var created: [String]

    /// A pointer from explicit values.
    public init(store: String, folder: String, config: String, lead: String, plan: String, created: [String] = []) {
        self.store = store
        self.folder = folder
        self.config = config
        self.lead = lead
        self.plan = plan
        self.created = created
    }

    /// The pointer file of a store folder.
    static func path(store: String) -> String { store + "/attach" }

    /// The attach id of a team folder: the first 16 bytes of the SHA-256 of its canonical path,
    /// upper-case hex, so it reads as a store team id and never as a path.
    public static func id(folder: String) -> String {
        let digest = SHA256.hash(data: Data(VmuxTeamFolder.canonical(folder).utf8))
        return digest.prefix(16).map { String(format: "%02X", $0) }.joined()
    }

    /// The pointer of a store folder, nil when it holds none (one failed open for a team that is
    /// not attached).
    public static func read(store: String) -> VmuxTeamAttachment? {
        guard let text = try? String(contentsOfFile: path(store: store), encoding: .utf8) else { return nil }
        var fields: [String: String] = [:]
        for row in text.split(separator: "\n") {
            let cells = row.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            if cells.count == 2 { fields[String(cells[0])] = String(cells[1]) }
        }
        guard let folder = fields["folder"], folder.hasPrefix("/") else { return nil }
        let created = (fields["created"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        return VmuxTeamAttachment(store: store, folder: folder, config: fields["config"] ?? "", lead: fields["lead"] ?? "", plan: fields["plan"] ?? "", created: created)
    }

    /// The pointer's text.
    var text: String {
        ["folder\t\(folder)", "config\t\(config)", "lead\t\(lead)", "plan\t\(plan)", "created\t\(created.joined(separator: ":"))"].joined(separator: "\n") + "\n"
    }
}

/// Planning, applying and undoing an attach.
public enum VmuxTeamAttach {
    /// A seat name, as the folder scripts write it (scripts/seat_map.py `NAMED`).
    static let seatName = try! NSRegularExpression(pattern: "^[A-Z][A-Z0-9]*(?:-[A-Z0-9]+)*$")

    /// One terminal pane of the app's tree, as the CLI reads it (`system.tree`).
    public struct Pane: Equatable, Sendable {
        public var workspaceID: String
        public var workspaceTitle: String
        public var surfaceID: String
        public var ref: String
        public var title: String
        /// The pane's restart-stable id; nil when the app did not give it.
        public var stableSurfaceID: String?
        /// The agent it runs (`claude`, `codex`, `agy`), nil when not known.
        public var kind: String?

        /// A pane from explicit values.
        public init(workspaceID: String, workspaceTitle: String, surfaceID: String, ref: String, title: String, stableSurfaceID: String?, kind: String? = nil) {
            self.workspaceID = workspaceID
            self.workspaceTitle = workspaceTitle
            self.surfaceID = surfaceID
            self.ref = ref
            self.title = title
            self.stableSurfaceID = stableSurfaceID
            self.kind = kind
        }
    }

    /// The terminal panes of a `system.tree` answer (all windows): workspace id and title, pane
    /// id, ref, title and stable id (`stable_surface_id`, absent from an older app). `kinds` maps
    /// a pane's tty name to the agent found running on it. O(tree).
    public static func panes(fromTree tree: [String: Any], kinds: [String: String] = [:]) -> [Pane] {
        var found: [Pane] = []
        for window in tree["windows"] as? [[String: Any]] ?? [] {
            for workspace in window["workspaces"] as? [[String: Any]] ?? [] {
                let space = workspace["id"] as? String ?? ""
                let title = workspace["title"] as? String ?? ""
                for pane in workspace["panes"] as? [[String: Any]] ?? [] {
                    for surface in pane["surfaces"] as? [[String: Any]] ?? [] {
                        guard let id = surface["id"] as? String, (surface["type"] as? String ?? "terminal") == "terminal" else { continue }
                        let tty = ((surface["tty"] as? String) ?? "").replacingOccurrences(of: "/dev/", with: "")
                        found.append(Pane(workspaceID: space, workspaceTitle: title, surfaceID: id, ref: surface["ref"] as? String ?? id,
                                          title: surface["title"] as? String ?? "", stableSurfaceID: surface["stable_surface_id"] as? String, kind: kinds[tty]))
                    }
                }
            }
        }
        return found
    }

    /// One seat and the pane it was mapped to.
    public struct Mapped: Equatable, Sendable {
        public var seat: String
        public var pane: Pane
    }

    /// What an attach would do: the team, its lead pane, its seat panes, the panes left out
    /// (each with why), and the store folder it lives in.
    public struct Plan: Equatable, Sendable {
        public var store: VmuxTeamFolder
        public var name: String
        public var lead: Mapped
        public var seats: [Mapped]
        public var skipped: [String]
    }

    /// Why an attach or detach was refused, in words a person can act on.
    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// The facts of the team folder the planner needs.
    public struct FolderFacts: Equatable, Sendable {
        /// The seat folder names under `seats/`.
        public var seatFolders: Set<String>
        /// Whether `state/ledger.tsv` exists.
        public var hasLedger: Bool

        /// Facts from explicit values.
        public init(seatFolders: Set<String>, hasLedger: Bool) {
            self.seatFolders = seatFolders
            self.hasLedger = hasLedger
        }

        /// Reads them from the folder: one directory listing and one stat. Writes nothing.
        public static func read(folder: String) -> FolderFacts {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder + "/seats")) ?? []
            let seats = names.filter { name in
                var isFolder: ObjCBool = false
                return FileManager.default.fileExists(atPath: folder + "/seats/" + name, isDirectory: &isFolder) && isFolder.boolValue
            }
            return FolderFacts(seatFolders: Set(seats), hasLedger: FileManager.default.fileExists(atPath: folder + "/state/ledger.tsv"))
        }
    }

    // MARK: Planning

    /// Maps the team's panes, or refuses with the reason: a team file without `[team] name` or
    /// `folder`, a folder without `state/ledger.tsv`, no workspace with that exact name, or no
    /// single pane titled as the lead with a stable id. O(panes).
    public static func plan(config: VmuxTeamConfig, configPath: String, root: String, panes: [Pane], facts: FolderFacts, lead givenLead: String? = nil) -> Result<Plan, Refusal> {
        guard let name = config.name, !name.isEmpty else { return .failure(Refusal(description: "\(configPath) names no team ([team] name, the exact workspace name)")) }
        guard let folder = config.folder, folder.hasPrefix("/") else { return .failure(Refusal(description: "\(configPath) names no team folder ([team] folder)")) }
        guard facts.hasLedger else { return .failure(Refusal(description: "\(folder) has no state/ledger.tsv: not a folder team run by its scripts")) }
        guard let leadName = givenLead ?? config.lead, isSeatName(leadName) else {
            return .failure(Refusal(description: "\(configPath) names no lead seat ([team] lead); give one with --lead <SEAT>"))
        }
        let mine = panes.filter { $0.workspaceTitle == name }
        guard !mine.isEmpty else { return .failure(Refusal(description: "no workspace is named exactly '\(name)' ([team] name of \(configPath))")) }
        let ignore = config.values["seats.ignore"].flatMap { $0.isEmpty ? nil : try? NSRegularExpression(pattern: $0) }
        var counts: [String: Int] = [:]
        for pane in mine { counts[pane.title, default: 0] += 1 }
        var mapped: [Mapped] = []
        var skipped: [String] = []
        for pane in mine {
            let title = pane.title
            guard isSeatName(title) else { continue }
            if let ignore, ignore.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil { continue }
            if counts[title, default: 0] > 1 { skipped.append("\(title) \(pane.ref): \(counts[title] ?? 0) panes carry this title"); continue }
            if !facts.seatFolders.contains(title) { skipped.append("\(title) \(pane.ref): no seat folder seats/\(title)"); continue }
            guard let stable = pane.stableSurfaceID, VmuxTeamFolder.teamID(stableSurfaceID: stable) != nil else {
                skipped.append("\(title) \(pane.ref): the app gave no stable pane id"); continue
            }
            mapped.append(Mapped(seat: title, pane: pane))
        }
        if skipped.contains(where: { $0.hasPrefix(leadName + " ") }) {
            return .failure(Refusal(description: "the lead pane '\(leadName)' cannot be mapped: " + skipped.filter { $0.hasPrefix(leadName + " ") }.joined(separator: "; ")))
        }
        guard let lead = mapped.first(where: { $0.seat == leadName }) else {
            return .failure(Refusal(description: "no pane titled '\(leadName)' in workspace '\(name)': the lead's pane must be open (or give --lead <SEAT>)"))
        }
        let store = VmuxTeamFolder.canonical((VmuxTeamFolder.canonical(root) as NSString).appendingPathComponent(VmuxTeamAttachment.id(folder: folder)))
        let plan = resolvedPlan(config.values["team.plan"], folder: folder)
        let attachment = VmuxTeamAttachment(store: store, folder: VmuxTeamFolder.canonical(folder), config: VmuxTeamFolder.canonical(configPath), lead: leadName, plan: plan)
        let team = VmuxTeamFolder.attached(attachment, root: VmuxTeamFolder.canonical(root))
        return .success(Plan(store: team, name: name, lead: lead, seats: mapped.filter { $0.seat != leadName }.sorted { $0.seat < $1.seat }, skipped: skipped))
    }

    /// `[team] plan` as an absolute path (relative to the folder, `~` expanded); empty when unset.
    static func resolvedPlan(_ value: String?, folder: String) -> String {
        guard let value, !value.isEmpty else { return "" }
        let expanded = (value as NSString).expandingTildeInPath
        return VmuxTeamFolder.canonical(expanded.hasPrefix("/") ? expanded : (folder as NSString).appendingPathComponent(expanded))
    }

    /// Whether `text` is a seat name as the scripts write it.
    static func isSeatName(_ text: String) -> Bool {
        seatName.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    // MARK: Applying

    /// What `apply` changed: rows added to the registry and records written; zero of both on a
    /// second attach of the same panes.
    public struct Applied: Equatable, Sendable {
        public var rows: Int
        public var records: Int
        /// Records that pointed to another team before (seat, that team's id), put back by detach.
        public var replaced: [String]
    }

    /// Writes the plan: pointer, registry rows that changed (a new seat, a new pane or a new
    /// lead), by-pane records that differ. Nothing in the team folder. Idempotent.
    public static func apply(_ plan: Plan, when: String) throws -> Applied {
        let store = plan.store
        guard var attachment = store.attachment else { throw Refusal(description: "the plan has no store folder") }
        let fm = FileManager.default
        let existing = VmuxTeamAttachment.read(store: attachment.store)
        var created = existing?.created ?? []
        if existing == nil {
            for folder in [store.root, store.root + "/by-pane"] where !fm.fileExists(atPath: folder) { created.append(folder) }
        }
        attachment.created = created
        try fm.createDirectory(atPath: attachment.store, withIntermediateDirectories: true)
        if existing != attachment {
            try Data(attachment.text.utf8).write(to: URL(fileURLWithPath: VmuxTeamAttachment.path(store: attachment.store)), options: .atomic)
        }
        let team = VmuxTeamFolder.attached(attachment, root: store.root)
        var rows = 0
        try team.update { snapshot in
            var lines: [String] = []
            if snapshot.lead?.seat != plan.lead.seat || snapshot.lead?.stableSurfaceID.uppercased() != plan.lead.pane.stableSurfaceID?.uppercased() {
                lines.append(row(plan.lead, role: "lead", parent: VmuxLedger.none).row(event: "lead", when: when))
            }
            let open = Dictionary(snapshot.seats.map { ($0.seat, $0) }, uniquingKeysWith: { $1 })
            for seat in plan.seats {
                let entry = row(seat, role: "seat", parent: plan.lead.seat)
                if let old = open[seat.seat], old.stableSurfaceID.uppercased() == entry.stableSurfaceID.uppercased(), old.kind == entry.kind, old.parent == entry.parent { continue }
                lines.append(entry.row(event: "open", when: when))
            }
            rows = lines.count
            return VmuxTeamFolder.Rows(seats: lines)
        }
        var written = 0
        var replaced: [String] = []
        let ledger = attachment.store + "/attach-panes"
        var known = Set(((try? String(contentsOfFile: ledger, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { $0.split(separator: "\t", maxSplits: 1).first.map(String.init) })
        for mapped in [plan.lead] + plan.seats {
            guard let stable = mapped.pane.stableSurfaceID, let id = VmuxTeamFolder.teamID(stableSurfaceID: stable) else { continue }
            let parent = mapped.seat == plan.lead.seat ? VmuxLedger.none : plan.lead.seat
            let prior = VmuxTeamFolder.paneRecord(root: store.root, stableSurfaceID: stable)
            if prior == VmuxTeamFolder.PaneRecord(teamID: team.id, folder: team.folder, seat: mapped.seat, parent: parent) { continue }
            if !known.contains(id) {
                // The record this attach replaces (or none), kept once so detach can put it back.
                let before = (try? String(contentsOfFile: store.root + "/by-pane/" + id, encoding: .utf8))?.trimmingCharacters(in: .newlines) ?? ""
                try VmuxTeamFolder.append("\(id)\t\(before)\n", to: ledger)
                known.insert(id)
                if let prior, prior.teamID != team.id { replaced.append("\(mapped.seat) (was team \(prior.teamID))") }
            }
            try team.recordPane(stableSurfaceID: stable, seat: mapped.seat, parent: parent)
            written += 1
        }
        return Applied(rows: rows, records: written, replaced: replaced)
    }

    /// The registry row of a mapped pane.
    static func row(_ mapped: Mapped, role: String, parent: String) -> VmuxTeamSeat {
        let pane = mapped.pane
        var seat = VmuxTeamSeat(seat: mapped.seat, workspaceID: pane.workspaceID, surfaceID: pane.surfaceID, surfaceRef: pane.ref,
                                stableSurfaceID: (pane.stableSurfaceID ?? VmuxLedger.none).uppercased(), role: role, model: VmuxLedger.none,
                                account: VmuxLedger.none, session: VmuxLedger.none, openedAt: VmuxTeamSeats.stamp())
        seat.parent = parent
        seat.kind = pane.kind ?? "claude"
        return seat
    }

    // MARK: Undoing

    /// What detach removed.
    public struct Detached: Equatable, Sendable {
        public var records: Int
        public var restored: Int
        public var store: String
    }

    /// Undoes the attach of `folder` under `root`: each by-pane record it wrote that still names
    /// it is removed, or replaced by the record it overwrote; its store folder is deleted; the
    /// folders it created are removed when empty. Nil when the folder is not attached. Nothing in
    /// the team folder is touched.
    public static func detach(folder: String, root: String) throws -> Detached? {
        let base = VmuxTeamFolder.canonical(root)
        let store = VmuxTeamFolder.canonical((base as NSString).appendingPathComponent(VmuxTeamAttachment.id(folder: folder)))
        guard let attachment = VmuxTeamAttachment.read(store: store), VmuxTeamFolder.canonical(attachment.folder) == VmuxTeamFolder.canonical(folder) else { return nil }
        let fm = FileManager.default
        let id = (store as NSString).lastPathComponent
        var removed = 0
        var restored = 0
        for row in ((try? String(contentsOfFile: store + "/attach-panes", encoding: .utf8)) ?? "").split(separator: "\n") {
            let cells = row.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard let pane = cells.first, VmuxTeamFolder.teamID(stableSurfaceID: pane) == pane else { continue }
            let path = base + "/by-pane/" + pane
            guard let now = VmuxTeamFolder.paneRecord(root: base, stableSurfaceID: pane), now.teamID == id else { continue }
            let before = cells.count > 1 ? cells[1] : ""
            if before.isEmpty {
                try fm.removeItem(atPath: path)
                removed += 1
            } else {
                try Data((before + "\n").utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
                restored += 1
            }
        }
        try fm.removeItem(atPath: store)
        for folder in attachment.created.sorted(by: { $0.count > $1.count }) where ((try? fm.contentsOfDirectory(atPath: folder)) ?? ["x"]).isEmpty {
            try fm.removeItem(atPath: folder)
        }
        return Detached(records: removed, restored: restored, store: store)
    }
}
