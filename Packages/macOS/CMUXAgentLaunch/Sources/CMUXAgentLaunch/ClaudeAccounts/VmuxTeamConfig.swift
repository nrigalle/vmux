import Foundation

// Team commands (6 Dec 2026): the team's settings, read from its `team.toml` (the file the team
// scripts already use). Only what the commands need is read: `[team] folder, lead`, `[models]`
// (`role = "claude <model>"`), `[accounts] full_use`. The reader takes `[section]` headers and
// `key = value` lines whose value is a quoted string, a number or a boolean; arrays and tables
// inside values are kept as raw text and never interpreted. O(file size), one pass.

/// One team's settings.
public struct VmuxTeamConfig: Equatable, Sendable {
    /// `section.key` to its value (strings unquoted, the rest as written).
    public var values: [String: String]
    /// The file it was read from, for messages; empty when built in memory.
    public var path: String

    /// Settings from explicit values.
    public init(values: [String: String], path: String = "") {
        self.values = values
        self.path = path
    }

    /// Reads and parses a `team.toml`.
    public init(contentsOf path: String) throws {
        let text = try String(contentsOfFile: path, encoding: .utf8)
        self = Self.parse(text, path: path)
    }

    /// Parses the subset of TOML a team file uses; a line it cannot read is skipped.
    public static func parse(_ text: String, path: String = "") -> VmuxTeamConfig {
        var values: [String: String] = [:]
        var section = ""
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("["), !line.hasPrefix("[["), let close = line.firstIndex(of: "]") {
                section = String(line[line.index(after: line.startIndex)..<close]).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let equal = line.firstIndex(of: "=") else { continue }
            let key = line[..<equal].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, let value = scalar(String(line[line.index(after: equal)...]).trimmingCharacters(in: .whitespaces)) else { continue }
            values[section.isEmpty ? key : "\(section).\(key)"] = value
        }
        return VmuxTeamConfig(values: values, path: path)
    }

    /// One value without its quotes or trailing comment; nil for an unterminated string.
    static func scalar(_ text: String) -> String? {
        guard let quote = text.first, quote == "\"" || quote == "'" else {
            let bare = text.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            return bare.trimmingCharacters(in: .whitespaces)
        }
        var out = ""
        var escaped = false
        for character in text.dropFirst() {
            if escaped {
                out.append(character == "n" ? "\n" : character == "t" ? "\t" : character)
                escaped = false
            } else if character == "\\", quote == "\"" {
                escaped = true
            } else if character == quote {
                return out
            } else {
                out.append(character)
            }
        }
        return nil
    }

    // MARK: Settings the commands use

    /// The team's folder (seats/, briefs/, state/), with `~` expanded.
    public var folder: String? { values["team.folder"].map { ($0 as NSString).expandingTildeInPath } }
    /// The lead seat's name; nil when the file names none (no role is imposed then).
    public var lead: String? { values["team.lead"].flatMap { $0.isEmpty ? nil : $0 } }
    /// The exact Vmux workspace name of the team.
    public var name: String? { values["team.name"] }
    /// The fraction of a usage window at which an account counts as full.
    public var fullUse: Double {
        guard let text = values["accounts.full_use"], let value = Double(text), value > 0, value <= 1 else { return 0.95 }
        return value
    }

    /// Whether the team opted in to the idle gate (`[watch] idle_gate = true`). Off by default:
    /// a running team that does not opt in sees no new Stop hook (lead decision, 6 Dec 2026).
    public var idleGate: Bool { values["watch.idle_gate"]?.lowercased() == "true" }

    /// Minutes a seat stays idle, owing a unit, before it is `idle-owes` and its lead is woken
    /// (`[watch] idle_owes_minutes`, default ``VmuxTeamSeatProjection/defaultIdleOwesMinutes``).
    /// 0 is main's old rule (at the turn's end); a value that is no number, or below 0, reads as
    /// the default.
    public var idleOwesMinutes: Double {
        values["watch.idle_owes_minutes"].flatMap { Double($0) }.flatMap { $0 >= 0 && $0.isFinite ? $0 : nil } ?? VmuxTeamSeatProjection.defaultIdleOwesMinutes
    }

    /// The free-memory floor of gate G2 when the team sets none, whole percent (lead amendment
    /// A2, 6 Dec 2026: this Mac runs 7 seats at about 31 % free, so round 2's 45 % refused every
    /// open).
    public static let defaultMemoryFloor = 10

    /// The free-memory floor a new seat or build needs, whole percent: the team's own setting
    /// (`[floors] memory_percent`, else the scripts' `[watch] open_floor_percent`), else
    /// ``defaultMemoryFloor``.
    public var memoryFloor: Int {
        (values["floors.memory_percent"] ?? values["watch.open_floor_percent"]).flatMap { Int($0) }.map { max(0, $0) } ?? Self.defaultMemoryFloor
    }

    /// How many of the last memory trend readings must be above the floor
    /// (`[watch] open_floor_readings`, default 5).
    public var memoryReadings: Int { values["watch.open_floor_readings"].flatMap { Int($0) }.map { max(1, $0) } ?? 5 }

    /// The free disk a new seat or build needs, GiB: the owner's 15 GiB rule (6 Dec 2026), which
    /// a team may raise (`[floors] disk_gib`, else `[watch] open_min_free_disk_gib`) but never lower.
    public var diskFloorGiB: Double {
        let set = (values["floors.disk_gib"] ?? values["watch.open_min_free_disk_gib"]).flatMap { Double($0) } ?? 0
        return max(VmuxTeamLaunch.minimumFreeDiskGiB, set)
    }

    /// The agent and model of a role (`[models] builder = "claude claude-opus-5-5"`).
    public func model(role: String) -> (agent: String, model: String)? {
        guard let text = values["models.\(role)"] else { return nil }
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count == 2 else { return nil }
        return (words[0], words[1])
    }
}

// MARK: Settings the app's team notifier reads each tick (team-tune, 7 Dec 2026)

extension VmuxTeamFolder {
    /// The team file this team's settings come from: an attached team's pointer names it (else
    /// its folder's team.toml), a named team's is its folder's team.toml; nil for a store team,
    /// which keeps the defaults.
    public var configFile: String? {
        switch layout {
        case .store:
            return nil
        case .attached:
            if let given = attachment?.config, !given.isEmpty { return given }
            return VmuxTeamIdentity.configPath(folder: folder, environment: [:])
        case .named:
            return VmuxTeamIdentity.configPath(folder: folder, environment: [:])
        }
    }
}

/// A team's idle grace (seconds), read from its team file again only when the file changed:
/// one stat a call, so the app's 5 s tick follows an edited `[watch] idle_owes_minutes` without
/// reading the file each time. A missing or unreadable file gives the default.
public struct VmuxTeamIdleGrace: Sendable {
    /// The grace now, seconds.
    public private(set) var seconds = VmuxTeamSeatProjection.defaultIdleGrace
    /// The file and its modification time when last read.
    private var read: (file: String?, stamp: Date?)?

    /// The default grace until a file is read.
    public init() {}

    /// The grace of `file` (``VmuxTeamFolder/configFile``), seconds. O(1) when unchanged, else
    /// O(file size).
    public mutating func update(file: String?) -> Double {
        let stamp = file.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date }
        if let read, read.file == file, read.stamp == stamp { return seconds }
        read = (file, stamp)
        let config = stamp == nil ? nil : file.flatMap { try? VmuxTeamConfig(contentsOf: $0) }
        seconds = (config?.idleOwesMinutes ?? VmuxTeamSeatProjection.defaultIdleOwesMinutes) * 60
        return seconds
    }
}
