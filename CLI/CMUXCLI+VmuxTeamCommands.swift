import CMUXAgentLaunch
import Darwin
import Foundation

// MARK: - `cmux team open|send|deliver|ledger|idle|close` (team commands, 6 Dec 2026)
//
// Team management as deterministic commands, so a team needs no scripts of its own. No role is
// imposed: whoever runs them leads; a `team.toml` is optional (defaults below). The pure
// decisions live in CMUXAgentLaunch (`VmuxLedger`, `VmuxTeamSeats`, `VmuxTeamLaunch`, the team
// account rule); this file gathers the facts (files, hook store, app socket) and acts.
// - State lives in the team folder (VmuxTeamFolder): a team file's folder keeps round 2's
//   layout (`state/seats.tsv`, `state/ledger.tsv` + `ledger.lock`, `state/team-wakes.log`,
//   `seats/<SEAT>/`, `briefs/<SEAT>.md`); a team with no team file lives in the store,
//   `~/.vmux/teams/<lead's stable pane id>/`, found from any of its panes by stable pane id
//   (`by-pane/`), so a Vmux restart that re-mints runtime ids loses nothing. Every append to the
//   ledger or the registry goes through `VmuxTeamFolder.update`: one lock, then the snapshot.
// - Verbs of later units (DESIGN.md §4) are dispatched here to their own files, so no two units
//   edit one file: ask (unit 2, +VmuxTeamOrders), report and floors (unit 3, +VmuxTeamGates),
//   hook (unit 4, +VmuxTeamHooks), ack, adopt and revive (unit 5, +VmuxTeamLifecycle), mcp
//   (unit 6, +VmuxTeamMCP), status (unit 7, +VmuxTeamStatus); plan and fsck are the store's
//   (+VmuxTeamStore).
// - One delivery path (unit 2): every message is a record in the app's agent message journal,
//   delivered by the seat's own hooks and exported to its MAILBOX.md and ORDERS.md; `deliver`
//   is the nudge, the one fixed line ever typed (CMUXCLI+VmuxTeamOrders.swift).
// - Every refusal is named and leaves nothing written. Exit 0 done, 1 not done, 2 refused.

/// A team's files, from its `team.toml` or its store folder.
struct VmuxTeamFiles {
    let config: VmuxTeamConfig
    /// The config file, absolute; empty when the team runs on defaults.
    let configPath: String
    /// The team folder and its layout (store or named), with the ledger's configured lead.
    let store: VmuxTeamFolder

    /// The team folder, absolute.
    var folder: String { store.folder }

    /// The options that make a detached `cmux team` reach this same team.
    var options: [String] { configPath.isEmpty ? ["--folder", folder] : ["--config", configPath, "--folder", folder] }

    var state: String { store.state }
    var registry: String { store.seats }
    var ledger: String { store.ledger }
    var wakeLog: String { state + "/team-wakes.log" }

    /// A seat's own folder (`seats/<SEAT>`).
    func seatFolder(_ seat: String) -> String { folder + "/seats/" + seat }
    /// A seat's mailbox.
    func mailbox(_ seat: String) -> String { seatFolder(seat) + "/MAILBOX.md" }
    /// The seat's read mark, shared with the team scripts: the delivery lock, the checkpoint
    /// (confirmed position) and its exported line count. An attached team's are its scripts'
    /// own, in the folder's `state/`, never copies in the store.
    func seatLock(_ seat: String) -> String { store.scriptsState + "/ping-locks/" + seat }
    func checkpoint(_ seat: String) -> String { store.scriptsState + "/ping-locks/" + seat + ".json" }
    func readMark(_ seat: String) -> String { store.scriptsState + "/read-mark/" + seat }
}

extension CMUXCLI {
    /// Options of the team commands that take a value.
    static let vmuxTeamValueOptions: Set<String> = ["--config", "--folder", "--role", "--model", "--brief", "--workspace", "--minutes", "--timeout", "--children", "--every", "--kind", "--cwd", "--since", "--lead"]
    /// Options of the team commands that take no value.
    static let vmuxTeamFlags: Set<String> = ["--if-idle", "--wait", "--json", "--md", "--force"]
    /// The verbs `runVmuxTeamManagement` handles (they need the app socket).
    static let vmuxTeamVerbs: Set<String> = ["open", "send", "deliver", "ledger", "idle", "ls", "wait", "close", "watch", "ask", "report", "ack", "adopt", "revive", "mcp", "attach"]
    /// The verbs `runVmuxTeamWithoutApp` handles: files only, no app socket (a hook must stay fast).
    static let vmuxTeamFileVerbs: Set<String> = ["plan", "fsck", "floors", "hook", "status", "detach"]

    /// Handles the team verbs that need the app; false for any other verb.
    func runVmuxTeamManagement(commandArgs: [String], client: SocketClient, jsonOutput: Bool = false) throws -> Bool {
        guard let verb = commandArgs.first, Self.vmuxTeamVerbs.contains(verb) else { return false }
        let args = Array(commandArgs.dropFirst())
        // Attach names its team by the team file alone: no started team is needed or looked up.
        if verb == "attach" {
            runVmuxTeamAttach(args: args, client: client)
            return true
        }
        let words = Self.vmuxTeamPositional(args)
        let files = try vmuxTeamFiles(args)
        switch verb {
        case "open": try runVmuxTeamOpen(words: words, args: args, files: files, client: client)
        case "send": runVmuxTeamSend(words: words, args: args, files: files, client: client)
        case "wait": try runVmuxTeamWait(args: args, files: files, client: client)
        case "deliver": runVmuxTeamDeliverCommand(words: words, files: files, client: client)
        case "ledger": try runVmuxTeamLedger(words: words, files: files, client: client)
        case "idle": try runVmuxTeamIdle(args: args, files: files, client: client)
        case "ls": try runVmuxTeamIdle(args: args, files: files, client: client, json: jsonOutput || args.contains("--json"))
        case "watch": try runVmuxTeamWatch(args: args, files: files, client: client)
        case "ask": try runVmuxTeamAsk(words: words, args: args, files: files, client: client)
        case "report": try runVmuxTeamReport(words: words, args: args, files: files, client: client)
        case "ack": try runVmuxTeamAck(words: words, args: args, files: files, client: client)
        case "adopt": try runVmuxTeamAdopt(words: words, args: args, files: files, client: client)
        case "revive": try runVmuxTeamRevive(words: words, args: args, files: files, client: client)
        case "mcp": try runVmuxTeamMCP(args: args, files: files, client: client)
        default: try runVmuxTeamClose(words: words, args: args, files: files, client: client)
        }
        return true
    }

    /// Handles the team verbs that read and write files only; false for any other verb. A
    /// `hook` never fails its caller: the unit's entry prints `{}` on any fault.
    func runVmuxTeamWithoutApp(commandArgs: [String]) -> Bool {
        guard let verb = commandArgs.first, Self.vmuxTeamFileVerbs.contains(verb) else { return false }
        let args = Array(commandArgs.dropFirst())
        let words = Self.vmuxTeamPositional(args)
        if verb == "hook" {
            runVmuxTeamHook(words: words, args: args)
            return true
        }
        if verb == "status" {
            runVmuxTeamStatus(words: words, args: args)
            return true
        }
        if verb == "detach" {
            runVmuxTeamDetach(args: args)
            return true
        }
        do {
            let files = try vmuxTeamFiles(args)
            switch verb {
            case "plan": try runVmuxTeamPlan(words: words, files: files)
            case "fsck": try runVmuxTeamFsck(files: files)
            default: try runVmuxTeamFloors(args: args, files: files)
            }
        } catch {
            FileHandle.standardError.write(Data("cmux team \(verb): \(error)\n".utf8))
            Darwin.exit(1)
        }
        return true
    }

    /// The arguments that are not options or option values.
    static func vmuxTeamPositional(_ args: [String]) -> [String] {
        var words: [String] = []
        var skip = false
        for arg in args {
            if skip { skip = false; continue }
            if vmuxTeamValueOptions.contains(arg) { skip = true; continue }
            if vmuxTeamFlags.contains(arg) { continue }
            words.append(arg)
        }
        return words
    }

    /// Finds the team file: `--config`, `$VMUX_TEAM_CONFIG`, the started team of this workspace,
    /// then `team.toml` in `--folder` (else in the current folder). With none, the team runs on
    /// defaults (no configured lead, models from `--model`) in its store folder
    /// (``VmuxTeamFolder/locate(folderOption:stableSurfaceID:seatFolder:root:)``: `--folder`, the
    /// caller pane's team by stable pane id, `VMUX_TEAM_FOLDER`, else a new team of the caller's
    /// own pane), and outside a Vmux pane in the current folder as before. Throws when a named
    /// file cannot be read.
    func vmuxTeamFiles(_ args: [String]) throws -> VmuxTeamFiles {
        let cwd = FileManager.default.currentDirectoryPath
        let absolute: (String) -> String = { raw in
            let expanded = (raw as NSString).expandingTildeInPath
            return ((expanded.hasPrefix("/") ? expanded : cwd + "/" + expanded) as NSString).standardizingPath
        }
        let folderOption = optionValue(args, name: "--folder").map(absolute)
        let env = ProcessInfo.processInfo.environment
        var path = optionValue(args, name: "--config") ?? env["VMUX_TEAM_CONFIG"].flatMap { $0.isEmpty ? nil : $0 }
        if path == nil, let workspace = env["CMUX_WORKSPACE_ID"], let team = VmuxTeamStore.standard().team(workspaceID: workspace) {
            path = team.configPath
        }
        // An explicit team folder brings its own team file, never the current folder's.
        let local = (folderOption ?? cwd) + "/team.toml"
        if path == nil, FileManager.default.isReadableFile(atPath: local) { path = local }
        let seatFolder = env["VMUX_TEAM_FOLDER"].flatMap { $0.isEmpty ? nil : absolute($0) }
        // A launched seat does not inherit its opener's VMUX_TEAMS_DIR: a store folder lies
        // directly in its root, next to `by-pane/`, so that root decides (the hook's rule,
        // VmuxTeamHook). Unit 2 live check: a helper's `team send LEAD` found no team without it.
        let root = VmuxTeamOrderCheck.root(forTeamFolder: seatFolder, fallbackRoot: VmuxTeamFolder.standardRoot(environment: env))
        let stable = env["CMUX_STABLE_SURFACE_ID"].flatMap { $0.isEmpty ? nil : $0 }
        // A seat the app restored lost VMUX_TEAM_CONFIG: its pane's record finds a named team's
        // folder, and that folder's own team.toml its configured lead (unit 5).
        if path == nil, folderOption == nil, let located = VmuxTeamFolder.locate(folderOption: nil, stableSurfaceID: stable, seatFolder: seatFolder, root: root),
           located.layout != .store {
            // An attached team (`cmux team attach`) names its team file in its pointer.
            path = located.attachment.flatMap { $0.config.isEmpty ? nil : $0.config } ?? VmuxTeamIdentity.configPath(folder: located.folder, environment: env)
        }
        guard let given = path else {
            let store = VmuxTeamFolder.locate(folderOption: folderOption, stableSurfaceID: stable, seatFolder: seatFolder, root: root) ?? VmuxTeamFolder.at(cwd, root: root)
            return VmuxTeamFiles(config: VmuxTeamConfig(values: [:]), configPath: "", store: store)
        }
        let file = absolute(given)
        let config: VmuxTeamConfig
        do { config = try VmuxTeamConfig(contentsOf: file) } catch {
            throw CLIError(message: "cmux team: cannot read the team file \(file)")
        }
        var store = VmuxTeamFolder.at(folderOption ?? config.folder ?? (file as NSString).deletingLastPathComponent, root: root)
        store.ledgerLead = config.lead
        return VmuxTeamFiles(config: config, configPath: file, store: store)
    }

    /// The caller's seat name as it claims it: `TEAM_SEAT`, else the seat its pane was recorded
    /// as (by stable pane id), else nil (the person's own terminal). A claim only: commands
    /// that act on another seat prove it with ``vmuxTeamCaller(seats:client:files:)``.
    static func vmuxTeamClaimedSeat(_ files: VmuxTeamFiles) -> String? {
        let env = ProcessInfo.processInfo.environment
        if let seat = env["TEAM_SEAT"], !seat.isEmpty { return seat }
        guard let stable = env["CMUX_STABLE_SURFACE_ID"], !stable.isEmpty,
              let record = VmuxTeamFolder.paneRecord(root: files.store.root, stableSurfaceID: stable),
              VmuxTeamFolder.canonical(record.folder) == files.folder else { return nil }
        return record.seat
    }

    /// Appends registry rows under the team lock and refreshes the snapshot; false when it
    /// could not be written.
    @discardableResult
    static func vmuxTeamRegister(_ rows: [String], files: VmuxTeamFiles) -> Bool {
        (try? files.store.update { _ in VmuxTeamFolder.Rows(seats: rows) }) != nil
    }

    // MARK: Shared facts

    /// The open seats of the registry (empty when there is none).
    static func vmuxTeamSeats(_ files: VmuxTeamFiles) -> [String: VmuxTeamSeat] {
        VmuxTeamSeats.open(registry: (try? String(contentsOfFile: files.registry, encoding: .utf8)) ?? "")
    }

    /// The ledger's lines and its replay; throws on a malformed stored line.
    static func vmuxTeamLedger(_ files: VmuxTeamFiles) throws -> (lines: [VmuxLedgerLine], ledger: VmuxLedger) {
        let text = (try? String(contentsOfFile: files.ledger, encoding: .utf8)) ?? ""
        do {
            let lines = try VmuxLedger.parse(text)
            return (lines, VmuxLedger.replay(lines, lead: files.config.lead))
        } catch {
            throw CLIError(message: "cmux team: \(files.ledger): \(error)")
        }
    }

    /// The seat's pane now: by its stable pane id through the hook store's live record (a Vmux
    /// restore re-mints runtime ids), else the ids it was opened with.
    static func vmuxTeamTarget(_ seat: VmuxTeamSeat) -> (workspace: String, surface: String) {
        if seat.stableSurfaceID != VmuxLedger.none,
           let record = liveClaudeSessionRecords().first(where: { $0.stableSurfaceId?.caseInsensitiveCompare(seat.stableSurfaceID) == .orderedSame }) {
            return (record.workspaceId, record.surfaceId)
        }
        return (seat.workspaceID, seat.surfaceID)
    }

    /// `cmux team idle-gate`, the Stop hook of a team seat (the wrapper adds it only for a pane
    /// launched with `TEAM_SEAT` and `CMUX_TEAM_IDLE_GATE=1`): prints Claude's `decision: block`
    /// with the reason when the seat builds an open unit with no staged or held event, once per
    /// unit (the unit is then written to `seats/<SEAT>/.idle-gated`); else `{}`. Off unless the
    /// team opted in (`CMUX_TEAM_IDLE_GATE=1`, or `[watch] idle_gate = true` in its team file):
    /// a running team that did neither sees no change (lead decision on TEAM-REVIEW finding 9).
    /// Never fails the hook: any missing fact lets the stop through. Reads two small files.
    func runVmuxTeamIdleGate(args: [String]) {
        defer { fflush(stdout) }
        let env = ProcessInfo.processInfo.environment
        guard let seat = env["TEAM_SEAT"], VmuxLedger.isSeatName(seat), let files = try? vmuxTeamFiles(args),
              env["CMUX_TEAM_IDLE_GATE"] == "1" || files.config.idleGate, let (_, ledger) = try? Self.vmuxTeamLedger(files) else {
            print("{}")
            return
        }
        let marks = files.seatFolder(seat) + "/.idle-gated"
        let gated = Set(((try? String(contentsOfFile: marks, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
        guard let gate = VmuxTeamSeats.idleGate(seat: seat, ledger: ledger, gated: gated), Self.vmuxTeamAppend(gate.unit + "\n", to: marks),
              let data = try? JSONSerialization.data(withJSONObject: ["decision": "block", "reason": gate.reason], options: [.sortedKeys]) else {
            print("{}")
            return
        }
        print(String(decoding: data, as: UTF8.self))
    }

    /// Refuses a verb whose unit is not built yet (exit 2, nothing written).
    static func vmuxTeamNotBuilt(_ verb: String, unit: Int) -> Never {
        vmuxTeamRefuse("\(verb): not built yet (unit \(unit) of the team design)")
    }

    /// Prints a refusal on stderr and exits 2: nothing was written.
    static func vmuxTeamRefuse(_ message: String) -> Never {
        FileHandle.standardError.write(Data("REFUSED \(message)\n".utf8))
        Darwin.exit(2)
    }
}
