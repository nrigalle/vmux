import CMUXAgentLaunch
import Darwin
import Foundation

// MARK: - `cmux team open|send|deliver|ledger|idle|close` (team commands, 6 Dec 2026)
//
// Team management as deterministic commands, so a team needs no scripts of its own. No role is
// imposed: whoever runs them leads; a `team.toml` is optional (defaults below). The pure
// decisions live in CMUXAgentLaunch (`VmuxLedger`, `VmuxTeamSeats`, `VmuxTeamLaunch`, the team
// account rule); this file gathers the facts (files, hook store, app socket) and acts.
// - State lives in the team folder (`--folder`, else `[team] folder` of the team file, else the
//   team file's folder, else the current folder): `state/seats.tsv` (seat
//   registry), `state/ledger.tsv` (+ `ledger.lock`), `state/team-wakes.log`, and the
//   `seats/<SEAT>/` and `briefs/<SEAT>.md` files the team already keeps.
// - One delivery path: every message is a mailbox line; `deliver` types one line pointing at
//   the lines not delivered yet and moves the seat's read mark only when the agent's own submit
//   event (or its transcript when the event stream is refused) proves it: the guaranteed paste
//   of `cmux paste --submit`. `send` = mailbox line + deliver; ledger wakes run deliver. The
//   read mark is the team scripts' own (see CMUXCLI+VmuxTeamDelivery.swift), so the scripts and
//   the commands never type a line twice.
// - Every refusal is named and leaves nothing written. Exit 0 done, 1 not done, 2 refused.

/// A team's files, from its `team.toml`.
struct VmuxTeamFiles {
    let config: VmuxTeamConfig
    /// The config file, absolute; empty when the team runs on defaults.
    let configPath: String
    /// The team folder, absolute.
    let folder: String

    /// The options that make a detached `cmux team` reach this same team.
    var options: [String] { configPath.isEmpty ? ["--folder", folder] : ["--config", configPath, "--folder", folder] }

    var state: String { folder + "/state" }
    var registry: String { state + "/seats.tsv" }
    var ledger: String { state + "/ledger.tsv" }
    var wakeLog: String { state + "/team-wakes.log" }

    /// A seat's own folder (`seats/<SEAT>`).
    func seatFolder(_ seat: String) -> String { folder + "/seats/" + seat }
    /// A seat's mailbox.
    func mailbox(_ seat: String) -> String { seatFolder(seat) + "/MAILBOX.md" }
    /// The seat's read mark, shared with the team scripts: the delivery lock, the checkpoint
    /// (confirmed position) and its exported line count.
    func seatLock(_ seat: String) -> String { state + "/ping-locks/" + seat }
    func checkpoint(_ seat: String) -> String { state + "/ping-locks/" + seat + ".json" }
    func readMark(_ seat: String) -> String { state + "/read-mark/" + seat }
}

extension CMUXCLI {
    /// Options of the team commands that take a value.
    static let vmuxTeamValueOptions: Set<String> = ["--config", "--folder", "--role", "--model", "--brief", "--workspace", "--minutes", "--timeout", "--children", "--every"]
    /// Options of the team commands that take no value.
    static let vmuxTeamFlags: Set<String> = ["--if-idle", "--wait", "--json"]
    /// The verbs `runVmuxTeamManagement` handles.
    static let vmuxTeamVerbs: Set<String> = ["open", "send", "deliver", "ledger", "idle", "ls", "wait", "close", "watch"]

    /// Handles `cmux team open|send|deliver|ledger|idle|ls|wait|close|watch`; false for any other verb.
    func runVmuxTeamManagement(commandArgs: [String], client: SocketClient, jsonOutput: Bool = false) throws -> Bool {
        guard let verb = commandArgs.first, Self.vmuxTeamVerbs.contains(verb) else { return false }
        let args = Array(commandArgs.dropFirst())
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
        default: try runVmuxTeamClose(words: words, files: files, client: client)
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
    /// then `team.toml` in `--folder` (else in the current folder); with none, the team runs on defaults in `--folder` or the current
    /// folder (no lead, models from `--model`). Throws when a named file cannot be read.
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
        guard let given = path else {
            return VmuxTeamFiles(config: VmuxTeamConfig(values: [:]), configPath: "", folder: folderOption ?? seatFolder ?? cwd)
        }
        let file = absolute(given)
        let config: VmuxTeamConfig
        do { config = try VmuxTeamConfig(contentsOf: file) } catch {
            throw CLIError(message: "cmux team: cannot read the team file \(file)")
        }
        return VmuxTeamFiles(config: config, configPath: file, folder: folderOption ?? config.folder ?? (file as NSString).deletingLastPathComponent)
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

    /// Prints a refusal on stderr and exits 2: nothing was written.
    static func vmuxTeamRefuse(_ message: String) -> Never {
        FileHandle.standardError.write(Data("REFUSED \(message)\n".utf8))
        Darwin.exit(2)
    }
}
