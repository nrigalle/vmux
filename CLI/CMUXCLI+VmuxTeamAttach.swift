import CMUXAgentLaunch
import Darwin
import Foundation

// MARK: - `cmux team attach|detach` (7 Dec 2026)
//
// Binds a folder team that runs on its own scripts to the team mechanism, from any agent pane of
// the owner: the team is named by its team.toml, its panes are found the way its scripts find
// them, and every Vmux file goes to the store (VmuxTeamAttach). Nothing is written in the team
// folder and no seat is restarted. `detach` undoes it exactly. The decisions are the package's;
// this file reads the app's tree, the agents on the panes' terminals, and prints.

extension CMUXCLI {
    /// `cmux team attach [--config <team.toml>] [--lead <SEAT>]`: maps the team's lead and seat
    /// panes, writes the store's pointer, registry rows and by-pane records that changed, and says
    /// what takes effect when. Exit 0 attached (or already), 2 refused with the reason.
    func runVmuxTeamAttach(args: [String], client: SocketClient) {
        let (config, path) = Self.vmuxTeamAttachConfig(args)
        let tree: [String: Any]
        do { tree = try client.sendV2(method: "system.tree", params: ["all_windows": true]) } catch {
            Self.vmuxTeamRefuse("attach: the app's pane tree cannot be read (\(Self.oneLine(error)))")
        }
        var panes = VmuxTeamAttach.panes(fromTree: tree)
        let ttys = panes.filter { $0.workspaceTitle == config.name }.compactMap { Self.vmuxTeamAttachTTY(tree, surface: $0.surfaceID) }
        let kinds = Self.vmuxTeamAgentKinds(ttys: ttys)
        panes = VmuxTeamAttach.panes(fromTree: tree, kinds: kinds).map { pane in
            var pane = pane
            // An older app gives no stable id in its tree: a Claude pane's hook record has it.
            if pane.stableSurfaceID == nil { pane.stableSurfaceID = Self.claudeSessionRecord(surfaceId: pane.surfaceID)?.stableSurfaceId }
            return pane
        }
        let env = ProcessInfo.processInfo.environment
        let root = VmuxTeamFolder.standardRoot(environment: env)
        let folder = config.folder ?? ""
        let plan: VmuxTeamAttach.Plan
        switch VmuxTeamAttach.plan(config: config, configPath: path, root: root, panes: panes, facts: .read(folder: folder), lead: optionValue(args, name: "--lead")) {
        case .success(let made): plan = made
        case .failure(let why): Self.vmuxTeamRefuse("attach: \(why)")
        }
        let applied: VmuxTeamAttach.Applied
        do { applied = try VmuxTeamAttach.apply(plan, when: VmuxTeamSeats.stamp()) } catch {
            FileHandle.standardError.write(Data("cmux team attach: \(error)\n".utf8))
            Darwin.exit(1)
        }
        let team = plan.store
        let fresh = applied.rows + applied.records > 0
        print("\(fresh ? "ATTACHED" : "ALREADY ATTACHED") \(plan.name) (\(team.folder)): lead \(plan.lead.seat) on \(plan.lead.pane.ref), \(plan.seats.count) seat\(plan.seats.count == 1 ? "" : "s"); "
            + "\(applied.rows) registry row\(applied.rows == 1 ? "" : "s") and \(applied.records) pane record\(applied.records == 1 ? "" : "s") written in \(team.state); nothing written in the team folder")
        for seat in plan.seats { print("- \(seat.seat) \(seat.pane.ref) \(seat.pane.kind ?? "claude")") }
        for line in plan.skipped { print("left out: \(line)") }
        for line in applied.replaced { print("took over the pane record of \(line); detach puts it back") }
        print(Self.vmuxTeamAttachPlanLine(team))
        print("mail: new MAILBOX.md lines of Claude seats reach them through the message journal, nothing typed, once; the scripts' sweep and ledger waker share their read mark, so nothing is told twice until their lead retires them. Codex and agy seats keep the scripts' delivery.")
        print("hooks: every Claude session this Vmux launched carries the team hooks: the plan line, the protocol after a compaction, and the digests start at once, no relaunch. The team_* MCP tools come with a session's launch (CMUX_TEAM_MCP, default all): a session started before this Vmux gets them at its next start.")
        print("seats opened later by the folder's scripts: run cmux team attach again (it only adds what changed); undo: cmux team detach")
    }

    /// `cmux team detach [--config <team.toml>]`: removes what attach wrote, exactly. Exit 0.
    func runVmuxTeamDetach(args: [String]) {
        let (config, _) = Self.vmuxTeamAttachConfig(args)
        let root = VmuxTeamFolder.standardRoot(environment: ProcessInfo.processInfo.environment)
        guard let folder = config.folder else { Self.vmuxTeamRefuse("detach: the team file names no folder ([team] folder)") }
        do {
            guard let done = try VmuxTeamAttach.detach(folder: folder, root: root) else {
                print("NOT ATTACHED \(VmuxTeamFolder.canonical(folder)): nothing to undo")
                return
            }
            print("DETACHED \(config.name ?? folder): \(done.records) pane record\(done.records == 1 ? "" : "s") removed, \(done.restored) put back as they were, \(done.store) deleted; the team folder was not touched")
        } catch {
            FileHandle.standardError.write(Data("cmux team detach: \(error)\n".utf8))
            Darwin.exit(1)
        }
    }

    // MARK: Facts

    /// The team file attach and detach act on: `--config`, else `VMUX_TEAM_CONFIG`, else
    /// `team.toml` in the current folder. Refused (exit 2) when there is none or it is unreadable.
    static func vmuxTeamAttachConfig(_ args: [String]) -> (VmuxTeamConfig, String) {
        let cwd = FileManager.default.currentDirectoryPath
        let given = CMUXCLI.vmuxTeamOptionValue(args, name: "--config") ?? ProcessInfo.processInfo.environment["VMUX_TEAM_CONFIG"].flatMap { $0.isEmpty ? nil : $0 } ?? cwd + "/team.toml"
        let expanded = (given as NSString).expandingTildeInPath
        let path = ((expanded.hasPrefix("/") ? expanded : cwd + "/" + expanded) as NSString).standardizingPath
        guard let config = try? VmuxTeamConfig(contentsOf: path) else {
            vmuxTeamRefuse("no readable team file at \(path): name the team with --config <team.toml>")
        }
        return (config, path)
    }

    /// The value after `name` in `args`, nil when absent (a static twin of `optionValue`).
    static func vmuxTeamOptionValue(_ args: [String], name: String) -> String? {
        guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    /// The tty name (`ttys012`) of a pane in the tree, nil when it has none.
    static func vmuxTeamAttachTTY(_ tree: [String: Any], surface: String) -> String? {
        for window in tree["windows"] as? [[String: Any]] ?? [] {
            for workspace in window["workspaces"] as? [[String: Any]] ?? [] {
                for pane in workspace["panes"] as? [[String: Any]] ?? [] {
                    for item in pane["surfaces"] as? [[String: Any]] ?? [] where item["id"] as? String == surface {
                        let tty = ((item["tty"] as? String) ?? "").replacingOccurrences(of: "/dev/", with: "")
                        return tty.isEmpty ? nil : tty
                    }
                }
            }
        }
        return nil
    }

    /// The agent running on each tty (`claude`, `codex`, `agy`), by one `ps` over all of them,
    /// read the way the scripts read it (scripts/seat_map.py `agent`). Empty when ps fails.
    static func vmuxTeamAgentKinds(ttys: [String]) -> [String: String] {
        guard !ttys.isEmpty else { return [:] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-t", ttys.joined(separator: ","), "-o", "tty=,comm="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        var kinds: [String: String] = [:]
        for row in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let cells = row.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard cells.count == 2 else { continue }
            let tty = cells[0].hasPrefix("tty") ? String(cells[0]) : "tty" + cells[0]
            let name = (String(cells[1]).trimmingCharacters(in: .whitespaces) as NSString).lastPathComponent
            for kind in ["codex", "agy", "claude"] where name == kind && (kinds[tty] == nil || kinds[tty] == "claude") { kinds[tty] = kind }
        }
        return kinds
    }

    /// Where the attached team's plan comes from, as one line.
    static func vmuxTeamAttachPlanLine(_ team: VmuxTeamFolder) -> String {
        let plan = team.plan
        guard FileManager.default.fileExists(atPath: plan) else {
            return "plan: no plan file yet; the lead writes one with team_plan (or cmux team plan set FILE), kept in \(plan)"
        }
        let source = plan == team.attachment?.plan ? "[team] plan of the team file" : plan.hasPrefix(team.state + "/") ? "the store" : "the folder's plan.md"
        return "plan: \(plan) (\(source)); its first line and steps are the lead's plan line"
    }
}
