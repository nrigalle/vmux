import Foundation

// A seat the app restored (unit 5, from unit 2's live check): after a restart Vmux relaunches
// each agent with its pane's environment, which no longer holds what `team open` exported
// (TEAM_SEAT, VMUX_TEAM_FOLDER, VMUX_TEAM_CONFIG). Its stable pane id survives (F5), and so
// does its `by-pane` record: that record alone names its team folder and seat. A named team
// (a folder with its own team.toml) also gets that file back from its folder, so its configured
// lead is not lost with VMUX_TEAM_CONFIG. Read cost: one record, one stat.

/// Who a pane is in its team, from durable records first, its launch environment second.
public struct VmuxTeamIdentity: Equatable, Sendable {
    /// The team folder, with the configured lead of a named team's team.toml.
    public var store: VmuxTeamFolder
    public var seat: String
    /// The seat that opened it, nil for the lead or when unknown.
    public var parent: String?
    /// The named team's team.toml, nil for a store team or a named one without it.
    public var configPath: String?
    /// Found by the pane's record (true) or only by the environment (a seat still starting).
    public var recorded: Bool

    /// The pane's team and seat: its `by-pane` record under the store root (VMUX_TEAMS_DIR else
    /// ~/.vmux/teams), else TEAM_SEAT with VMUX_TEAM_FOLDER. Nil for a pane in no team.
    public static func resolve(environment: [String: String]) -> VmuxTeamIdentity? {
        let stable = environment["CMUX_STABLE_SURFACE_ID"].flatMap { $0.isEmpty ? nil : $0 }
        var root = VmuxTeamFolder.standardRoot(environment: environment)
        var found: (folder: String, seat: String, parent: String?, recorded: Bool)?
        if let stable, let record = VmuxTeamFolder.paneRecord(root: root, stableSurfaceID: stable) {
            found = (record.folder, record.seat, VmuxLedger.isSeatName(record.parent) ? record.parent : nil, true)
        } else if let seat = environment["TEAM_SEAT"], VmuxLedger.isSeatName(seat), let folder = environment["VMUX_TEAM_FOLDER"], folder.hasPrefix("/") {
            found = (folder, seat, nil, false)
            // A store folder lies directly in its root, next to `by-pane/` (VmuxTeamHook's rule).
            let parent = (VmuxTeamFolder.canonical(folder) as NSString).deletingLastPathComponent
            if FileManager.default.fileExists(atPath: parent + "/by-pane") { root = parent }
        }
        guard let found else { return nil }
        var store = VmuxTeamFolder.at(found.folder, root: root)
        // An attached team's pointer names its team file; a named team's is found as before.
        let config = store.layout == .attached ? store.attachment.flatMap { $0.config.isEmpty ? nil : $0.config } ?? configPath(folder: store.folder, environment: environment)
            : store.layout == .named ? configPath(folder: store.folder, environment: environment) : nil
        if let config { store.ledgerLead = (try? VmuxTeamConfig(contentsOf: config))?.lead }
        return VmuxTeamIdentity(store: store, seat: found.seat, parent: found.parent, configPath: config, recorded: found.recorded)
    }

    /// A named team's file: VMUX_TEAM_CONFIG while the launch still exports it, else the
    /// folder's own team.toml; nil when neither is readable.
    public static func configPath(folder: String, environment: [String: String]) -> String? {
        let candidates = [environment["VMUX_TEAM_CONFIG"].flatMap { $0.isEmpty ? nil : $0 }, folder + "/team.toml"].compactMap { $0 }
        return candidates.first { FileManager.default.isReadableFile(atPath: $0) }
    }
}

// MARK: - ack, adopt, revive (DESIGN.md §1 notifier and "lead gone", §3 G5; unit 5)

/// The rules of `cmux team ack|adopt|revive`: each refusal names what would pass. Pure.
public enum VmuxTeamLifecycle {
    /// The acked lines for `keys`, or why not: every key must be a key the notifier wrote
    /// (wakes.tsv) or a line of the board (`needsNow`); a caller that holds a seat must be
    /// the key's recipient or the team's lead (another seat's news is not its to ack).
    public static func ack(keys: [String], caller: String?, lead: String?, lines: [VmuxTeamWakeLine], needsNow: [String], time: String) -> (lines: [VmuxTeamWakeLine], refusal: String?) {
        guard !keys.isEmpty else { return ([], "ack: usage cmux team ack <key> [<key>...] (the [KEY] at the end of a digest line)") }
        var result: [VmuxTeamWakeLine] = []
        for key in keys {
            let last = lines.last { $0.key == key }
            let onBoard = needsNow.contains { $0.hasSuffix(" [\(key)]") }
            guard last != nil || onBoard else { return ([], "ack: no wake or board line has the key \(key); copy it from a digest line's [KEY]") }
            let to = last?.to ?? lead ?? VmuxLedger.none
            if let caller, caller != to, caller != lead {
                return ([], "ack: \(key) is \(to)'s to answer, not \(caller)'s")
            }
            let kind = last?.kind ?? key.split(separator: "|").dropFirst().first.map(String.init) ?? VmuxLedger.none
            result.append(VmuxTeamWakeLine(time: time, key: key, to: to, kind: kind, state: "acked", tries: last?.tries ?? 0, awake: nil))
        }
        return (result, nil)
    }

    /// The lead's agent seen running in its pane: its session and process.
    public struct LiveAgent: Equatable, Sendable {
        public var session: String
        public var pid: Int32

        /// A running agent from explicit values.
        public init(session: String, pid: Int32) {
            self.session = session
            self.pid = pid
        }
    }

    /// Why a pane may not adopt this team's seats, nil when it may (the owner's case: a lead
    /// that went wrong was quit, and a fresh agent in a new pane is asked to take over). The
    /// team must have a recorded lead (a named team's lead is its team.toml's), the caller a
    /// Vmux pane in no team, and the lead must be gone: no agent running in its pane (its pane
    /// may stay open), and for a lead with no agent kind (a person's terminal) a pane the app
    /// proved gone. While the lead lives the refusal says how to stop it.
    public static func adoptRefusal(lead: VmuxTeamSeat?, configuredLead: String?, probe: VmuxTeamPaneProbe?, agent: LiveAgent?, callerStable: String?, callerSeat: (seat: String, team: String)?) -> String? {
        if let configuredLead { return "adopt: this team's lead is \(configuredLead), set in its team.toml; change it there" }
        guard let lead else { return "adopt: this team has no recorded lead" }
        guard let callerStable, VmuxTeamFolder.teamID(stableSurfaceID: callerStable) != nil else {
            return "adopt: run it from a Vmux pane (CMUX_STABLE_SURFACE_ID unset)"
        }
        if lead.stableSurfaceID.caseInsensitiveCompare(callerStable) == .orderedSame { return "adopt: this pane already leads the team" }
        if let callerSeat { return "adopt: this pane is \(callerSeat.seat) of team \(callerSeat.team); adopt from a pane in no team" }
        if let agent {
            return "adopt: lead \(lead.seat)'s agent still runs in its pane (session \(agent.session.prefix(8)), pid \(agent.pid)): quit it there (/exit, or close its pane), then run cmux team adopt again"
        }
        guard VmuxTeamNudge.knownKinds.contains(lead.kind) else {
            switch probe {
            case .gone?: return nil
            case .live?: return "adopt: lead \(lead.seat) is a terminal with no agent and its pane still answers; close that pane first, then run cmux team adopt again"
            case .unknown(let why)?: return "adopt: lead \(lead.seat)'s pane is not proven gone (\(why)); retry once the app answers not_found"
            case nil: return "adopt: lead \(lead.seat)'s pane is not proven gone (no pane id recorded)"
            }
        }
        return nil
    }

    /// The store teams a caller in `workspace` may mean by a bare `cmux team adopt`: those whose
    /// lead row was in that workspace. Input: team id to its lead row. Sorted ids.
    public static func adoptCandidates(leads: [String: VmuxTeamSeat], workspace: String?) -> [String] {
        guard let workspace, !workspace.isEmpty else { return [] }
        return leads.filter { $0.value.workspaceID.caseInsensitiveCompare(workspace) == .orderedSame }.keys.sorted()
    }

    /// Why a seat may not be revived, nil when it may: it must be an open seat whose pane the
    /// app proved gone, and the caller its opener or the team's lead.
    public static func reviveRefusal(seat: String, row: VmuxTeamSeat?, probe: VmuxTeamPaneProbe, caller: String?, lead: String?) -> String? {
        guard let row else { return "revive: \(seat) is no open seat of this team; open it with cmux team open \(seat)" }
        switch probe {
        case .live: return "revive: \(seat)'s pane is alive; send it an order instead (cmux team send \(seat) \"...\")"
        case .unknown(let why): return "revive: \(seat)'s pane is not proven gone (\(why)); retry once the app answers not_found"
        case .gone: break
        }
        guard let caller, caller == row.parent || caller == lead else {
            return "revive: only \(row.parent == VmuxLedger.none ? "the lead" : row.parent) (its opener) or the lead revives \(seat)"
        }
        return nil
    }

    /// The brief of a revived seat: why it was reopened, where its notes are, then its brief.
    public static func reviveBrief(seat: String, unit: String, folder: String, brief: String) -> String {
        "# Revived: \(seat) on unit \(unit)\nYour pane was gone; Vmux reopened you on the same unit. Read \(folder)/HANDOFF.md and \(folder)/REPORT.md first if they exist, then go on.\n\n" + brief
    }
}
