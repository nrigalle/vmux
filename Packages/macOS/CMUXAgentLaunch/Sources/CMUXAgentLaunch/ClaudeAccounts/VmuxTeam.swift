import Foundation

// Vmux install A (16 Nov 2026), item 1: a team is one workspace. The pane that types
// `cmux team start --plan <file>` is the lead; every other Claude pane of that workspace is a
// seat (new panes join by themselves). No roles, no message routing, no task bookkeeping: the
// old team mode stays dropped.
//
// Files, one per team, under `~/.vmux/teams` (`VMUX_TEAMS_DIR` moves it, for tests):
//   <lead stable pane id>.json   VmuxTeam; kept with `stoppedAt` once stopped (history)
// A team is keyed by the lead's stable pane id (`CMUX_STABLE_SURFACE_ID`), which survives
// account moves, compactions and Vmux restarts. Runtime workspace and pane ids are re-minted
// when Vmux restores a session, so the ones stored here are refreshed whenever they are seen
// again (``VmuxTeamStore/refresh(leadStableSurfaceID:workspaceID:leadSurfaceID:)``).
// These files are new: no reader of `state.json` or of the hook store ever sees them.

/// One started (or stopped) team.
public struct VmuxTeam: Codable, Equatable, Sendable {
    /// The workspace's name when the team started (for example "Atlas team"); the brain
    /// label of its sessions (item 6).
    public var name: String
    /// The lead pane's restart-stable id: the team's key.
    public var leadStableSurfaceID: String
    /// The lead pane's and its workspace's runtime ids, as last seen.
    public var leadSurfaceID: String
    public var workspaceID: String
    /// The plan and rules file the lead and the owner wrote.
    public var planPath: String
    public var startedAt: Double
    /// Item 3(b): a seat or the lead at a Fable limit, on an account with credit left, goes to
    /// Opus in place instead of being parked or moved. Nil (older file) means on.
    public var opusOnFableLimit: Bool?
    /// Set by `cmux team stop`; a stopped team is history, never acted on.
    public var stoppedAt: Double?
    /// The team's `team.toml` (`cmux team start --config`), read by `cmux team open|send|
    /// ledger|idle|close` run in this workspace. Nil (older file) means none given.
    public var configPath: String?

    /// Creates a team from explicit values.
    public init(name: String, leadStableSurfaceID: String, leadSurfaceID: String, workspaceID: String, planPath: String, startedAt: Double, opusOnFableLimit: Bool? = nil, configPath: String? = nil) {
        self.name = name
        self.leadStableSurfaceID = leadStableSurfaceID
        self.leadSurfaceID = leadSurfaceID
        self.workspaceID = workspaceID
        self.planPath = planPath
        self.startedAt = startedAt
        self.opusOnFableLimit = opusOnFableLimit
        self.configPath = configPath
    }

    /// Whether item 3(b) is on for this team (the default).
    public var switchesToOpusOnFableLimit: Bool { opusOnFableLimit ?? true }

    /// The team's name as one brain label (``VmuxTeamStore/plainLabel(_:)``).
    public var label: String? { VmuxTeamStore.plainLabel(name) }
}

/// A pane's place in a team.
public enum VmuxTeamRole: String, Sendable {
    case lead
    case seat
}

/// Why `cmux team start` refused.
public enum VmuxTeamError: Error, Equatable, Sendable {
    /// Another pane leads a started team in this workspace (its name and lead pane).
    case otherLead(team: String, leadSurfaceID: String)
    /// The plan file cannot be read.
    case planUnreadable(String)
    /// The caller is not inside a Vmux pane (no pane or workspace variable).
    case notInPane
}

/// Reads and writes the team files.
public struct VmuxTeamStore: Sendable {
    public let root: URL

    /// A store at `root`.
    public init(root: URL) {
        self.root = root
    }

    /// The store at `$VMUX_TEAMS_DIR`, else `~/.vmux/teams`.
    public static func standard(environment: [String: String] = ProcessInfo.processInfo.environment) -> VmuxTeamStore {
        if let dir = environment["VMUX_TEAMS_DIR"], !dir.isEmpty {
            return VmuxTeamStore(root: URL(fileURLWithPath: (dir as NSString).expandingTildeInPath))
        }
        return VmuxTeamStore(root: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".vmux/teams"))
    }

    /// Every team file, started or stopped; an unreadable file is skipped.
    public func allTeams() -> [VmuxTeam] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.sorted().compactMap { name in
            guard let data = try? Data(contentsOf: root.appendingPathComponent(name)) else { return nil }
            return try? JSONDecoder().decode(VmuxTeam.self, from: data)
        }
    }

    /// The started teams.
    public func teams() -> [VmuxTeam] {
        allTeams().filter { $0.stoppedAt == nil }
    }

    /// The started team of a workspace (runtime id, case-insensitive), or nil.
    public func team(workspaceID: String) -> VmuxTeam? {
        teams().first { $0.workspaceID.caseInsensitiveCompare(workspaceID) == .orderedSame }
    }

    /// The started team the lead pane `stableSurfaceID` leads, or nil.
    public func team(leadStableSurfaceID: String) -> VmuxTeam? {
        teams().first { $0.leadStableSurfaceID.caseInsensitiveCompare(leadStableSurfaceID) == .orderedSame }
    }

    /// A pane's role: the lead (its stable id is the team's key), or a seat (another pane of
    /// the team's workspace); nil outside every started team.
    public func role(workspaceID: String, stableSurfaceID: String?) -> (team: VmuxTeam, role: VmuxTeamRole)? {
        guard let team = team(workspaceID: workspaceID) else { return nil }
        let isLead = stableSurfaceID.map { $0.caseInsensitiveCompare(team.leadStableSurfaceID) == .orderedSame } ?? false
        return (team, isLead ? .lead : .seat)
    }

    /// Starts a team led by the calling pane. Starting again from the same lead pane updates
    /// the plan and the setting; another pane leading a started team in the same workspace is
    /// refused (stop it first).
    @discardableResult
    public func start(_ team: VmuxTeam) throws -> VmuxTeam {
        if let other = self.team(workspaceID: team.workspaceID),
           other.leadStableSurfaceID.caseInsensitiveCompare(team.leadStableSurfaceID) != .orderedSame {
            throw VmuxTeamError.otherLead(team: other.name, leadSurfaceID: other.leadSurfaceID)
        }
        try write(team)
        return team
    }

    /// Stops the started team of a workspace. Its file is kept as history, with its stop time,
    /// under `<key>.stopped-<time>.history`: no `.json` file is left, so the wrapper's check
    /// at each launch (any `*.json` here?) costs nothing once every team is stopped. Returns
    /// the stopped team, or nil when none was started there.
    @discardableResult
    public func stop(workspaceID: String, now: Double) throws -> VmuxTeam? {
        guard var team = team(workspaceID: workspaceID) else { return nil }
        team.stoppedAt = now
        try write(team)
        let file = fileURL(for: team.leadStableSurfaceID)
        let history = root.appendingPathComponent("\(file.deletingPathExtension().lastPathComponent).stopped-\(Int(now)).history")
        try FileManager.default.moveItem(at: file, to: history)
        return team
    }

    /// The `.history` files of stopped teams.
    public func history() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { $0.hasSuffix(".history") }.sorted().map { root.appendingPathComponent($0) }
    }

    /// Records where a team's lead is now (after a Vmux restart its runtime ids change).
    /// Returns true when the file changed.
    @discardableResult
    public func refresh(leadStableSurfaceID: String, workspaceID: String, leadSurfaceID: String) -> Bool {
        guard var team = team(leadStableSurfaceID: leadStableSurfaceID),
              team.workspaceID != workspaceID || team.leadSurfaceID != leadSurfaceID else { return false }
        team.workspaceID = workspaceID
        team.leadSurfaceID = leadSurfaceID
        return (try? write(team)) != nil
    }

    /// Writes one team file atomically.
    func write(_ team: VmuxTeam) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let file = fileURL(for: team.leadStableSurfaceID)
        guard file.lastPathComponent != ".json" else { throw CocoaError(.fileWriteInvalidFileName) }
        try encoder.encode(team).write(to: file, options: .atomic)
    }

    /// The file of the team a lead pane leads: its stable id, upper-case, hex digits and dashes
    /// only (nothing else can reach a path).
    func fileURL(for leadStableSurfaceID: String) -> URL {
        let name = leadStableSurfaceID.uppercased().filter { $0.isHexDigit || $0 == "-" }
        return root.appendingPathComponent("\(name).json")
    }

    // MARK: Brain label (item 6)

    /// A team name as one brain label: the brain keeps a label only when it matches
    /// `[A-Za-z0-9][A-Za-z0-9 _.-]{0,63}` (the memory tool's plain-label rule), so
    /// any other character becomes a space, runs of spaces fold, and the result is cut to 64.
    /// Nil when nothing usable is left.
    public static func plainLabel(_ name: String) -> String? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _.-")
        let mapped = String(String.UnicodeScalarView(name.unicodeScalars.map { allowed.contains($0) ? $0 : " " }))
        let words = mapped.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        let trimmed = words.drop { !($0.isLetter || $0.isNumber) }
        let label = String(trimmed.prefix(64)).trimmingCharacters(in: .whitespaces)
        return label.isEmpty ? nil : label
    }

    /// `BRAIN_SESSION_LABELS` with `label` added once (comma-separated, existing names kept
    /// first; the brain reads at most 8).
    public static func mergedLabels(existing: String?, adding label: String) -> String {
        let names = (existing ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if names.contains(label) { return names.joined(separator: ",") }
        return (names + [label]).joined(separator: ",")
    }
}
