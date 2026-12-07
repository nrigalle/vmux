import CMUXAgentLaunch
import CryptoKit
import Darwin
import Foundation

// MARK: - The five team verbs (team commands, 6 Dec 2026); see CMUXCLI+VmuxTeamCommands.swift.

extension CMUXCLI {
    /// How long `open` waits for the new seat's brief in its transcript, seconds.
    static let vmuxTeamLaunchWait: Double = 120

    // MARK: open

    /// `cmux team open <SEAT> [--model <m> | --role <role>] [--brief <file>] [--workspace <id>]`:
    /// a split pane in the team's workspace, the model given (else the role's in the optional
    /// `[models]`, else `[models] default`, else `opus`), the team account rule, the wrapper shim,
    /// the brief as first message; confirmed when the seat's own transcript holds the brief. The
    /// caller (its pane's seat, else `TEAM_SEAT`) is recorded as its parent. Refused before any
    /// pane below 15 GiB free disk or the team's free-memory floor (``vmuxTeamOpenGate(files:)``).
    /// A seat whose brief is not confirmed is still recorded (its pane runs an agent), so a
    /// second open is refused instead of starting another (TEAM-REVIEW finding 5). A role whose
    /// agent is `agy` opens an Antigravity seat: the pane's agy shim, no Claude account, confirmed
    /// by the antigravity hook store and agy's prompt history. Cost: one split, one respawn, then
    /// a poll of the hook store every 0.5 s until the brief shows.
    ///
    /// Gate G2 (unit 3), before any pane or write: a brief that is missing or empty, a name an
    /// open seat holds unless the app says its pane is gone (``VmuxTeamSeats/nameRefusal(seat:recorded:probe:)``),
    /// the disk and memory floors (``vmuxTeamOpenGate(files:)``). An opened seat's work folder
    /// (`--cwd`, or a store team's default) is kept in `state/workdirs/<SEAT>`: gate G1 takes a
    /// proof from it as well as from the seat folder.
    ///
    /// Team store (unit 1): with no configured lead, the first open from a pane makes that pane
    /// the team's lead (``VmuxTeamFolder/found(caller:stableSurfaceID:workspaceID:surfaceID:when:kind:)``);
    /// the seat is recorded with its kind, its parent (the caller, else the lead) and its
    /// automatic unit (named after it, checked by its parent), in one locked append; its stable
    /// pane id gets a `by-pane` record. `--cwd` sets the seat's working folder (default: the
    /// team folder, or for a store team the caller's).
    ///
    /// Kinds (unit 8): `--kind claude|codex|agy`, or a role's agent in `[models]`. Every kind
    /// starts through its pane shim, gets the brief as its first prompt, its hooks (protocol,
    /// orders, status) and the team MCP from its wrapper, and is confirmed by its own record and
    /// transcript holding the brief (``vmuxTeamAwaitKind(_:surface:prompt:since:wait:)``). Only a
    /// Claude seat takes a team account; a Codex or agy seat with no model runs its own default.
    func runVmuxTeamOpen(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        let env = ProcessInfo.processInfo.environment
        guard let seat = words.first, VmuxLedger.isSeatName(seat) else { Self.vmuxTeamRefuse("open: usage cmux team open <SEAT> [--model <m> | --role <role>] [--brief <file>] [--kind claude|codex|agy] [--cwd <dir>]") }
        let kindOption = optionValue(args, name: "--kind")
        if let kindOption, !VmuxTeamKind.all.contains(kindOption) { Self.vmuxTeamRefuse("open \(seat): --kind \(kindOption) is not a seat kind: claude, codex or agy") }
        let cwd = FileManager.default.currentDirectoryPath
        let workdir = optionValue(args, name: "--cwd").map { (($0 as NSString).expandingTildeInPath as NSString).standardizingPath }.map { $0.hasPrefix("/") ? $0 : cwd + "/" + $0 }
            ?? (files.store.layout == .store ? cwd : nil)
        var isDirectory: ObjCBool = false
        if let workdir, !(FileManager.default.fileExists(atPath: workdir, isDirectory: &isDirectory) && isDirectory.boolValue) {
            Self.vmuxTeamRefuse("open \(seat): --cwd \(workdir) is not a folder")
        }
        let role = optionValue(args, name: "--role") ?? VmuxLedger.none
        var chosen = optionValue(args, name: "--model")
        // Claude seats by default; `--kind`, or a role's agent, opens a Codex or agy seat.
        var agent = kindOption ?? "claude"
        if chosen == nil, role != VmuxLedger.none {
            guard let (roleAgent, roleModel) = files.config.model(role: role) else { Self.vmuxTeamRefuse("open \(seat): role '\(role)' has no model in [models] of the team file") }
            guard VmuxTeamKind.all.contains(roleAgent) else { Self.vmuxTeamRefuse("open \(seat): seats are claude, codex or agy (role \(role) is \(roleAgent))") }
            if let kindOption, kindOption != roleAgent { Self.vmuxTeamRefuse("open \(seat): --kind \(kindOption) but role \(role) is \(roleAgent): give one of them") }
            agent = roleAgent
            chosen = roleModel
        }
        // A Claude seat always names its model; Codex and agy keep their own default when none is given.
        let model: String? = chosen ?? (agent == "claude" ? files.config.model(role: "default")?.model ?? "opus" : nil)
        // The brief: --brief, else the seat's own BRIEF.md (store layout), else briefs/<SEAT>.md.
        let ownBrief = files.seatFolder(seat) + "/BRIEF.md"
        let brief = optionValue(args, name: "--brief").map { (($0 as NSString).expandingTildeInPath as NSString).standardizingPath }
            .map { $0.hasPrefix("/") ? $0 : cwd + "/" + $0 }
            ?? (FileManager.default.isReadableFile(atPath: ownBrief) ? ownBrief : files.folder + "/briefs/\(seat).md")
        guard FileManager.default.isReadableFile(atPath: brief) else { Self.vmuxTeamRefuse("open \(seat): write \(brief) first") }
        let briefText = (try? String(contentsOfFile: brief, encoding: .utf8)) ?? ""
        guard !briefText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            Self.vmuxTeamRefuse("open \(seat): the brief \(brief) is empty: write the task in it first")
        }
        let shimKey = VmuxTeamKind.shimVariable(agent) ?? "CMUX_CLAUDE_WRAPPER_SHIM"
        guard let shim = env[shimKey], FileManager.default.isExecutableFile(atPath: shim) else {
            if agent != "claude" {
                Self.vmuxTeamRefuse("open \(seat): no \(agent) wrapper shim in this pane (\(shimKey)): Vmux would not track the seat; run it from a Vmux pane")
            }
            Self.vmuxTeamRefuse("open \(seat): no wrapper shim in this pane (CMUX_CLAUDE_WRAPPER_SHIM): the account rotation would not see the seat; run it from a Vmux pane")
        }
        if let open = Self.vmuxTeamSeats(files)[seat], let flaw = VmuxTeamSeats.nameRefusal(seat: seat, recorded: open, probe: Self.vmuxTeamPaneProbe(open, client: client)) {
            Self.vmuxTeamRefuse("open \(seat): \(flaw)")
        }
        if let why = Self.vmuxTeamOpenGate(files: files) { Self.vmuxTeamRefuse("open \(seat): \(why)") }
        var parent = vmuxTeamCaller(seats: Self.vmuxTeamSeats(files), client: client, files: files).seat.flatMap { VmuxLedger.isSeatName($0) ? $0 : nil } ?? VmuxLedger.none
        // Lead = the caller: a team with no configured lead gets the caller's pane as its lead
        // (a team that has one keeps it); a caller with no seat name reports to that lead.
        if files.config.lead == nil, let stable = env["CMUX_STABLE_SURFACE_ID"], VmuxTeamFolder.teamID(stableSurfaceID: stable) != nil {
            // The lead's kind (unit 8): Claude, Codex or agy, from the wrapper that started it.
            let lead = try files.store.found(caller: parent == VmuxLedger.none ? nil : parent, stableSurfaceID: stable, workspaceID: env["CMUX_WORKSPACE_ID"] ?? VmuxLedger.none,
                                             surfaceID: env["CMUX_SURFACE_ID"] ?? VmuxLedger.none, when: VmuxTeamSeats.stamp(), kind: VmuxTeamKind.of(environment: env) ?? VmuxLedger.none)
            if parent == VmuxLedger.none { parent = lead }
        }
        let task = VmuxTeamFolder.task(fromBrief: briefText)
        // The team account rule is Claude's; Codex and agy seats run on the person's own logins.
        let account = agent == "claude" ? try vmuxTeamAccount(seat: seat, model: model ?? "opus", files: files) : nil
        guard let workspace = try vmuxTeamWorkspace(args: args, files: files, client: client) else {
            Self.vmuxTeamRefuse("open \(seat): the team's workspace is not open (name \(files.config.name ?? "unset"))")
        }
        // A seat opens as a split of the last seat pane, alternating right and down so the panes tile.
        let anchorFile = files.state + "/last-seat-split"
        let saved = ((try? String(contentsOfFile: anchorFile, encoding: .utf8)) ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        var params: [String: Any] = ["workspace_id": workspace, "direction": saved.count == 2 && saved[1] == "down" ? "down" : "right", "focus": false]
        if let anchor = saved.first, (try? client.sendV2(method: "surface.input_state", params: ["surface_id": anchor])) != nil {
            params["surface_id"] = anchor
        } else if let own = env["CMUX_SURFACE_ID"] {
            params["surface_id"] = own
            params["direction"] = "right"
        }
        let split = try client.sendV2(method: "surface.split", params: params)
        guard let surface = split["surface_id"] as? String else { throw CLIError(message: "cmux team open \(seat): the pane did not open: \(split)") }
        let ref = (split["surface_ref"] as? String) ?? surface
        _ = try? FileManager.default.createDirectory(atPath: files.seatFolder(seat), withIntermediateDirectories: true)
        Self.vmuxTeamAppend("", to: files.mailbox(seat))
        _ = try? "\(surface) \((params["direction"] as? String) == "right" ? "down" : "right")\n".write(toFile: anchorFile, atomically: true, encoding: .utf8)
        _ = try? client.sendV2(method: "tab.action", params: ["action": "rename", "workspace_id": workspace, "surface_id": surface, "title": seat])
        let rules = files.folder + "/CLAUDE.md"
        let prompt = VmuxTeamLaunch.prompt(seat: seat, brief: brief, rules: FileManager.default.fileExists(atPath: rules) ? rules : nil, mailbox: files.mailbox(seat))
        let teamBin = files.folder + "/scripts/team-bin"
        let idleGate = files.config.idleGate || env["CMUX_TEAM_IDLE_GATE"] == "1"
        let teamBinPath = FileManager.default.fileExists(atPath: teamBin) ? teamBin : nil
        let command: String
        switch agent {
        case "agy":
            command = VmuxTeamLaunch.agyStartCommand(folder: files.folder, seat: seat, model: model, prompt: prompt, agyPath: Self.vmuxTeamAgyPath(files: files), teamBin: teamBinPath, workdir: workdir)
        case "codex":
            command = VmuxTeamLaunch.codexStartCommand(folder: files.folder, seat: seat, model: model, prompt: prompt, teamBin: teamBinPath, workdir: workdir)
        default:
            command = VmuxTeamLaunch.startCommand(folder: files.folder, seat: seat, model: model ?? "opus", prompt: prompt, account: account, teamBin: teamBinPath, idleGate: idleGate, workdir: workdir)
        }
        let launchedAt = Date().timeIntervalSince1970
        _ = try client.sendV2(method: "surface.respawn", params: ["workspace_id": workspace, "surface_id": surface, "command": command, "focus": false])
        let wait = Double(optionValue(args, name: "--timeout") ?? "") ?? Self.vmuxTeamLaunchWait
        let confirmed = agent == "claude"
            ? Self.vmuxTeamAwaitBrief(surface: surface, prompt: prompt, since: launchedAt, wait: wait)
            : vmuxTeamAwaitKind(agent, surface: surface, prompt: prompt, since: launchedAt, wait: wait)
        let recordedModel = model ?? VmuxLedger.none
        guard let record = confirmed else {
            // The pane may well run the seat's agent: record it, so it is listed, closable, and
            // never doubled by a second open; its mailbox stays unmarked (nothing proven read).
            let live = vmuxTeamKindRecord(agent, surfaceId: surface)
            var entry = VmuxTeamSeat(seat: seat, workspaceID: workspace, surfaceID: surface, surfaceRef: ref, stableSurfaceID: live?.stableSurfaceId ?? VmuxLedger.none,
                                     role: role, model: recordedModel, account: account?.id ?? VmuxLedger.none, session: live?.sessionId ?? VmuxLedger.none, openedAt: VmuxTeamSeats.stamp())
            entry.parent = parent
            entry.kind = agent
            let unit = Self.vmuxTeamRegisterSeat(&entry, task: task, files: files)
            Self.vmuxTeamKeepWorkdir(workdir, seat: seat, files: files)
            let source = ["agy": "agy's session transcript", "codex": "its Codex rollout"][agent] ?? "its transcript"
            print("NOT CONFIRMED \(seat) on \(ref): \(source) does not hold the brief after the wait; recorded as open, \(unit) (close it with cmux team close \(seat) once looked at)")
            Darwin.exit(1)
        }
        let process = agent == "claude" ? Self.claudeSessionProcess(record) : nil
        let real = agent == "claude" ? process?.environment?[ClaudeAccountStore.chosenVariable] ?? account?.id ?? "-" : VmuxLedger.none
        var entry = VmuxTeamSeat(seat: seat, workspaceID: record.workspaceId, surfaceID: record.surfaceId, surfaceRef: ref, stableSurfaceID: record.stableSurfaceId ?? VmuxLedger.none,
                                 role: role, model: recordedModel, account: real, session: record.sessionId, openedAt: VmuxTeamSeats.stamp())
        entry.parent = parent
        entry.kind = agent
        // The mailbox starts delivered: the brief already went in as the first message.
        Self.vmuxTeamMarkAllRead(seat: seat, files: files)
        let unit = Self.vmuxTeamRegisterSeat(&entry, task: task, files: files)
        Self.vmuxTeamKeepWorkdir(workdir, seat: seat, files: files)
        let repicked = account.map { $0.id != real } == true ? ", the rotation repicked \(account?.id ?? "-") to \(real)" : ""
        print("OPENED \(seat) on \(ref) (\(agent) \(model ?? "default model"), account \(real), session \(record.sessionId)\(repicked)); parent \(parent), \(unit); team \(files.folder)")
    }

    /// The real agy named by the team file (`[terminal] agy_bin`), when it is an executable: Vmux's
    /// agy wrapper runs it as `CMUX_CUSTOM_ANTIGRAVITY_PATH` instead of searching PATH.
    static func vmuxTeamAgyPath(files: VmuxTeamFiles) -> String? {
        guard let value = files.config.values["terminal.agy_bin"] else { return nil }
        let path = (value as NSString).expandingTildeInPath
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    /// Every record of one kind's hook store (Vmux's hooks of that agent write them at session
    /// start and on each prompt and stop); empty for an unknown kind. One locked read.
    func vmuxTeamKindRecords(_ kind: String) -> [ClaudeHookSessionRecord] {
        let env = ProcessInfo.processInfo.environment
        guard let suffix = VmuxTeamKind.hookStore(kind) else { return [] }
        if kind == "claude" { return (try? ClaudeHookSessionStore().withLockedState(persist: false) { Array($0.sessions.values) }) ?? [] }
        let path = agentHookStatePath(sessionStoreSuffix: suffix, env: env)
        let store = ClaudeHookSessionStore(processEnv: env.merging(["CMUX_CLAUDE_HOOK_STATE_PATH": path], uniquingKeysWith: { _, new in new }))
        return (try? store.withLockedState(persist: false) { Array($0.sessions.values) }) ?? []
    }

    /// The newest record of a pane in its kind's hook store, or nil (Claude: a live one only).
    func vmuxTeamKindRecord(_ kind: String, surfaceId: String) -> ClaudeHookSessionRecord? {
        if kind == "claude" { return Self.claudeSessionRecord(surfaceId: surfaceId) }
        return vmuxTeamKindRecords(kind).filter { $0.surfaceId.caseInsensitiveCompare(surfaceId) == .orderedSame }.max { $0.updatedAt < $1.updatedAt }
    }

    /// Waits for a Codex or agy seat in the pane (unit 8): its kind's hook record whose own
    /// transcript holds the brief as a prompt taken since the launch (agy: a USER_INPUT step of
    /// its session transcript, integrate-3b F1, since agy 1.5.24 keeps no `-i` prompt in its
    /// history; Codex: a user message of its rollout). The record, or nil after `wait` seconds.
    /// Polls every 0.5 s; each poll reads at most 512 KiB of the transcript's end.
    func vmuxTeamAwaitKind(_ kind: String, surface: String, prompt: String, since: Double, wait: Double) -> ClaudeHookSessionRecord? {
        let deadline = Date().addingTimeInterval(wait)
        repeat {
            if let record = vmuxTeamKindRecord(kind, surfaceId: surface), let transcript = record.transcriptPath {
                let lines = ClaudeUsageReader.tailLines(ofFileAt: (transcript as NSString).expandingTildeInPath, maxBytes: 524_288)
                let holds = kind == "agy"
                    ? VmuxTeamKind.agyTranscriptHolds(prompt: prompt, since: since, lines: lines)
                    : VmuxTeamKind.codexRolloutHolds(prompt: prompt, since: since, lines: lines)
                if holds { return record }
            }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return nil
    }

    /// Whether a hook record's process still runs (same pid, same start time).
    static func vmuxTeamRecordLives(_ record: ClaudeHookSessionRecord) -> Bool {
        ClaudeAccountProcessIdentity.failedProcessPID(
            recordPID: record.pid.map { Int32($0) }, recordStartSeconds: record.pidStartSeconds,
            eventPID: nil, startSeconds: ClaudeAccountProcessIdentity.startSeconds(of:)
        ) != nil
    }

    /// What each Codex or agy seat is doing, from its own kind's hook record, in the words of
    /// `system.agent_status` (`working`, `done`, `needs-you`), with the record's transcript.
    /// Hooks decide for these kinds (unit 8): the app's status kept a Codex seat `working` for
    /// five minutes after its Stop hook ended the turn (live run 3, 7 Dec 2026). A Claude seat,
    /// a pane with no live record of its kind, or a lifecycle the record does not name is left
    /// out, so the caller keeps the app's word. One locked read per kind store: O(records + seats).
    func vmuxTeamHookStates(_ seats: [VmuxTeamSeat]) -> [String: (state: String, transcript: String?)] {
        var states: [String: (state: String, transcript: String?)] = [:]
        for kind in Set(seats.map(\.kind)) where kind != "claude" && VmuxTeamKind.all.contains(kind) {
            var newest: [String: ClaudeHookSessionRecord] = [:]
            for record in vmuxTeamKindRecords(kind) {
                let pane = record.surfaceId.uppercased()
                if newest[pane].map({ $0.updatedAt < record.updatedAt }) ?? true { newest[pane] = record }
            }
            for seat in seats where seat.kind == kind {
                guard let record = newest[Self.vmuxTeamTarget(seat).surface.uppercased()], Self.vmuxTeamRecordLives(record) else { continue }
                let word: String?
                switch record.agentLifecycle {
                case .running?, .backgroundWorkPending?: word = "working"
                case .idle?: word = "done"
                case .needsInput?: word = "needs-you"
                default: word = nil
                }
                if let word { states[seat.seat] = (word, record.transcriptPath) }
            }
        }
        return states
    }

    /// Records an opened seat in one locked append: its automatic unit when it can have one
    /// (a parent that is a seat name, no unit of that name yet, the rules accept the spec) and
    /// its `open` row; then its `by-pane` record when its stable pane id is known. Returns the
    /// words for the caller: `unit <name>`, or why there is none. The unit's spec tells nobody:
    /// the brief was the seat's first message.
    static func vmuxTeamRegisterSeat(_ entry: inout VmuxTeamSeat, task: String, files: VmuxTeamFiles) -> String {
        var said = "no unit (no parent seat to check it)"
        var seat = entry
        do {
            try files.store.update { snapshot in
                var rows = VmuxTeamFolder.Rows()
                if VmuxLedger.isSeatName(seat.parent) {
                    let ledger = snapshot.ledger()
                    let made = VmuxTeamFolder.automaticUnit(seat: seat.seat, caller: seat.parent, task: task, when: seat.openedAt, ledger: ledger)
                    if let line = made.line {
                        // The seat starts on its unit at open (unit 5): its clock (`max=`, G1's
                        // proof time) runs from now, and an idle seat that owes it is told.
                        let start = VmuxLedgerLine(when: seat.openedAt, unit: line.unit, seat: seat.seat, event: "start", digest: VmuxLedger.none, proof: VmuxLedger.none, note: "started at open")
                        rows.ledger = [line.row, start.row]
                        seat.unit = line.unit
                        said = "unit \(line.unit)"
                    } else if let open = ledger.units[seat.seat.lowercased()], open.closed.isEmpty {
                        seat.unit = open.name
                        said = "unit \(open.name) (kept: \(made.why ?? "exists"))"
                    } else {
                        said = "no unit (\(made.why ?? "refused"))"
                    }
                }
                rows.seats = [seat.row(event: "open", when: seat.openedAt)]
                return rows
            }
        } catch {
            // The pane runs: keep it listed even if the store refused the unit.
            seat.unit = VmuxLedger.none
            vmuxTeamAppend(seat.row(event: "open", when: seat.openedAt), to: files.registry)
            said = "no unit (\(error))"
        }
        entry = seat
        if entry.stableSurfaceID != VmuxLedger.none {
            try? files.store.recordPane(stableSurfaceID: entry.stableSurfaceID, seat: entry.seat, parent: entry.parent)
        }
        return said
    }

    /// What the floors (gate G2, `cmux team floors`) read now: free disk in GiB, the lower of
    /// `/` (the owner's `df -h /` rule: builds land there) and the team folder's disk (nil when
    /// either cannot be read); free memory in whole percent as the team scripts' `mem_gate.sh`
    /// reads it, `memory_pressure` now and, when the team keeps `state/mem-trend.tsv`, its last
    /// `[watch] open_floor_readings` readings (`[]`: none kept; nil: the log is unreadable).
    static func vmuxTeamFloorReadings(files: VmuxTeamFiles) -> (disk: Double?, live: Int?, trend: [Int]?) {
        let disks = [VmuxTeamLaunch.freeDiskGiB(at: "/"), VmuxTeamLaunch.freeDiskGiB(at: files.folder)]
        let trendPath = files.state + "/mem-trend.tsv"
        var trend: [Int]? = []
        if FileManager.default.fileExists(atPath: trendPath) {
            trend = (try? String(contentsOfFile: trendPath, encoding: .utf8)).map { text in
                text.split(separator: "\n").suffix(files.config.memoryReadings).compactMap { row in
                    row.split(separator: "\t", omittingEmptySubsequences: false).dropFirst().first.flatMap { Double($0) }.map { Int($0) }
                }
            }
        }
        return (disks.contains(nil) ? nil : disks.compactMap { $0 }.min(), vmuxTeamFreeMemoryPercent(), trend)
    }

    /// Why a new seat or build may not start now (the owner's disk floor, the team's memory
    /// floor: its own setting, else 10 %, lead amendment A2), or nil when both pass.
    static func vmuxTeamOpenGate(files: VmuxTeamFiles) -> String? {
        let now = vmuxTeamFloorReadings(files: files)
        return VmuxTeamLaunch.openRefusal(liveFree: now.live, trend: now.trend, memoryFloor: files.config.memoryFloor,
                                          freeDiskGiB: now.disk, diskFloorGiB: files.config.diskFloorGiB)
    }

    /// What the app says of a recorded seat's pane: it answers (live), `not_found` (gone), or
    /// anything else (not proven gone). One socket call.
    static func vmuxTeamPaneProbe(_ seat: VmuxTeamSeat, client: SocketClient) -> VmuxTeamPaneProbe {
        do {
            _ = try client.sendV2(method: "surface.input_state", params: ["surface_id": vmuxTeamTarget(seat).surface])
            return .live
        } catch where "\(error)".contains("not_found") {
            return .gone
        } catch {
            return .unknown("\(error)")
        }
    }

    /// Where an opened seat's work folder is kept for gate G1 (`state/workdirs/<SEAT>`).
    static func vmuxTeamWorkdirFile(_ seat: String, files: VmuxTeamFiles) -> String {
        files.state + "/workdirs/" + seat
    }

    /// Keeps the seat's work folder (nothing when it works in the team folder, whose seat
    /// folders are not its own).
    static func vmuxTeamKeepWorkdir(_ workdir: String?, seat: String, files: VmuxTeamFiles) {
        guard let workdir else { return }
        _ = vmuxTeamPublish(Data((workdir + "\n").utf8), to: vmuxTeamWorkdirFile(seat, files: files))
    }

    /// The machine's free memory, whole percent, from `/usr/bin/memory_pressure` (a few ms).
    static func vmuxTeamFreeMemoryPercent() -> Int? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/memory_pressure")
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard let line = text.split(separator: "\n").first(where: { $0.contains("free percentage") }) else { return nil }
        return Int(line.split(separator: " ").last?.trimmingCharacters(in: CharacterSet(charactersIn: "%")) ?? "")
    }

    /// The account for a new seat by Vmux's own account rule (``ClaudeAccountPicker/team(ceiling:)``,
    /// the team's ceiling as its full mark), or nil when the pool is off or empty (the wrapper
    /// then picks). Refuses when the pool has no account with room.
    func vmuxTeamAccount(seat: String, model: String, files: VmuxTeamFiles) throws -> ClaudeAccount? {
        let store = ClaudeAccountStore.standard()
        let pool = store.pool()
        guard !pool.isEmpty else { return nil }
        var excluded: Set<String> = []
        if let reserved = files.config.values["accounts.lead_account"], !["", "none"].contains(reserved), seat != files.config.lead { excluded.insert(reserved) }
        let picked = ClaudeAccountPicker.team(ceiling: files.config.fullUse).pick(from: pool, state: store.peekState(), now: Date().timeIntervalSince1970,
                                                                                 excluding: excluded, model: VmuxTeamLaunch.family(of: model))
        guard let picked else { Self.vmuxTeamRefuse("open \(seat): no Claude account has room under \(files.config.fullUse) for \(model)") }
        return picked
    }

    /// The team's workspace id: `--workspace`, else the workspace titled `[team] name`, else the
    /// caller's own.
    func vmuxTeamWorkspace(args: [String], files: VmuxTeamFiles, client: SocketClient) throws -> String? {
        if let given = optionValue(args, name: "--workspace") { return try normalizeWorkspaceHandle(given, client: client) }
        if let name = files.config.name, let listed = try? client.sendV2(method: "workspace.list"),
           let match = (listed["workspaces"] as? [[String: Any]])?.first(where: { ($0["title"] as? String) == name }) {
            return match["id"] as? String
        }
        return ProcessInfo.processInfo.environment["CMUX_WORKSPACE_ID"]
    }

    /// Waits for a live Claude record in the pane whose transcript holds the brief (sent or
    /// queued); the record, or nil after `wait` seconds.
    static func vmuxTeamAwaitBrief(surface: String, prompt: String, since: Double, wait: Double) -> ClaudeHookSessionRecord? {
        let deadline = Date().addingTimeInterval(wait)
        repeat {
            if let record = claudeSessionRecord(surfaceId: surface), let transcript = record.transcriptPath {
                switch ClaudeTranscriptEvidence.submitEvidence(text: prompt, since: since, transcriptLines: ClaudeUsageReader.tailLines(ofFileAt: transcript, maxBytes: 524_288)) {
                case .sent, .queued: return record
                case .differs, .none: break
                }
            }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return nil
    }

    // MARK: send and deliver

    /// `cmux team send <SEAT|lead|parent> <text> [--kind ...] [--if-idle] [--wait]`: one message
    /// on the app's journal, delivered by the seat's own hooks, never typed (unit 2,
    /// ``runVmuxTeamSendOrder(words:args:files:client:)``).
    func runVmuxTeamSend(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) {
        runVmuxTeamSendOrder(words: words, args: args, files: files, client: client)
    }

    /// The app's agent state of every terminal pane (the Herdr status projection), by upper-cased
    /// pane id; empty when the app does not answer.
    static func vmuxTeamAppStates(client: SocketClient) -> [String: String] {
        let rows = ((try? client.sendV2(method: "system.agent_status"))?["surfaces"] as? [[String: Any]]) ?? []
        var states: [String: String] = [:]
        for row in rows {
            if let surface = row["surface_id"] as? String, let state = row["state"] as? String { states[surface.uppercased()] = state }
        }
        return states
    }

    /// `cmux team wait [--children any|all|<SEAT>] [--timeout <s>]`: blocks until a child of the
    /// caller (a seat whose parent is `TEAM_SEAT`; every seat when the caller has no seat name)
    /// has news. `any`: one child leaves `working` (ended, blocked, stopped) after it was seen
    /// working, or the caller's own mailbox grows; `all`: no child is working; `<SEAT>`: that
    /// seat is not working. A child already idle when the wait starts is no news (TEAM-REVIEW
    /// finding 3); what each child was when the caller's last wait ended is kept in
    /// `state/wait-seen/<caller>`, so a child that ended between two waits is news at once. The
    /// timeout is a check-in: CHECK-IN with every child's state, exit 3. One app read a second;
    /// a Codex or agy child's state comes from its hook record (``vmuxTeamHookStates(_:)``).
    func runVmuxTeamWait(args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        let caller = Self.vmuxTeamClaimedSeat(files)
        let mode = optionValue(args, name: "--children") ?? "any"
        let seats = Self.vmuxTeamSeats(files)
        var children = seats.values.filter { caller == nil || $0.parent == caller }.map(\.seat).sorted()
        if !["any", "all"].contains(mode) {
            guard seats[mode] != nil else { Self.vmuxTeamRefuse("wait: \(mode) is not an open seat of this team") }
            children = [mode]
        }
        guard !children.isEmpty else { Self.vmuxTeamRefuse("wait: \(caller ?? "the caller") has no open child seat") }
        let surfaces = Dictionary(uniqueKeysWithValues: children.map { ($0, Self.vmuxTeamTarget(seats[$0]!).surface.uppercased()) })
        let mailbox = caller.map { files.mailbox($0) }
        let lines: () -> Int = { mailbox.map { VmuxTeamMailbox.lineCount((try? String(contentsOfFile: $0, encoding: .utf8)) ?? "") } ?? 0 }
        let startLines = lines()
        let limit = Double(optionValue(args, name: "--timeout") ?? "") ?? 600
        let started = Date()
        let seenPath = files.state + "/wait-seen/" + (caller ?? "-")
        var before: [String: String] = [:]
        for row in ((try? String(contentsOfFile: seenPath, encoding: .utf8)) ?? "").split(separator: "\n") {
            let cells = row.split(separator: "\t").map(String.init)
            if cells.count == 2, children.contains(cells[0]) { before[cells[0]] = cells[1] }
        }
        var now: [String: String] = [:]
        // Ends the wait: keeps what each child is now for the caller's next wait.
        let finish: (String, Int32) -> Never = { line, code in
            Self.vmuxTeamPublish(Data(children.map { "\($0)\t\(now[$0] ?? "stopped")\n" }.joined().utf8), to: seenPath)
            print(line)
            fflush(stdout)
            Darwin.exit(code)
        }
        let childSeats = children.compactMap { seats[$0] }
        repeat {
            let app = Self.vmuxTeamAppStates(client: client)
            let hooks = vmuxTeamHookStates(childSeats)
            now = Dictionary(uniqueKeysWithValues: children.map { ($0, hooks[$0]?.state ?? app[surfaces[$0]!] ?? "stopped") })
            switch mode {
            case "any":
                if let seat = children.first(where: { now[$0] != "working" && before[$0] == "working" }) { finish("NEWS \(seat) \(now[seat]!)", 0) }
                if lines() > startLines { finish("MAIL \(caller ?? "-"): \(lines() - startLines) new mailbox lines", 0) }
            default:
                if !now.values.contains("working") { finish("NEWS " + children.map { "\($0) \(now[$0]!)" }.joined(separator: ", "), 0) }
            }
            before = now
            Thread.sleep(forTimeInterval: 1)
        } while Date().timeIntervalSince(started) < limit
        finish("CHECK-IN after \(Int(limit)) s: " + children.map { "\($0) \(now[$0] ?? "stopped")" }.joined(separator: ", "), 3)
    }

    /// `cmux team deliver <SEAT>`: the nudge (unit 2, ``vmuxTeamNudge(seat:files:client:wait:)``):
    /// the fixed line typed once when messages wait for the seat in the journal, never over a
    /// draft. Exit 0 when nudged, held or nothing waits; 1 when it failed.
    func runVmuxTeamDeliverCommand(words: [String], files: VmuxTeamFiles, client: SocketClient) {
        guard let seat = words.first else { Self.vmuxTeamFail("?", "usage cmux team deliver <SEAT>") }
        guard let result = vmuxTeamNudge(seat: seat, files: files, client: client) else { Self.vmuxTeamFail(seat, "cannot take the delivery lock") }
        print("\(VmuxTeamSeats.stamp()) \(result.word) \(seat): \(result.detail)")
        fflush(stdout)
        if result.word == "UNSUBMITTED" || result.word == "WAKE-FAILED" { Darwin.exit(1) }
    }

    /// Prints `UNSUBMITTED <seat>: <why>` and exits 1.
    static func vmuxTeamFail(_ seat: String, _ why: String) -> Never {
        print("\(VmuxTeamSeats.stamp()) UNSUBMITTED \(seat): \(why)")
        fflush(stdout)
        Darwin.exit(1)
    }

    // MARK: ledger

    /// `cmux team ledger <unit> <event> [hash] [proof] [note...]` appends one event of the
    /// caller's seat (`TEAM_SEAT`) under the ledger lock, after the rules accept it; each seat it
    /// hands to gets the order in its mailbox and a detached `cmux team deliver` (outcome in
    /// `state/team-wakes.log`). A spec that hands the unit to a seat with no folder, or to a
    /// closed seat, is refused (TEAM-REVIEW finding 6: nobody would ever move it); a later event
    /// whose next seat cannot be told is logged, says NOT TOLD and exits 1. Gate G1 (unit 3):
    /// a stage needs its proof file, whose sha256 the tool writes in the note; a clear is
    /// refused once that file changed (``vmuxTeamProofGate(_:ledger:files:)``).
    /// `cmux team ledger show` prints the open units.
    func runVmuxTeamLedger(words: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        if words.first == "show" || words.first == "ready" {
            let (_, ledger) = try Self.vmuxTeamLedger(files)
            for unit in words.first == "ready" ? ledger.readyUnits : ledger.openUnits {
                let blocked = ledger.blockers(unit)
                let waits = blocked.isEmpty ? "waits on \(ledger.waitsOn(unit).joined(separator: ","))" : "after \(blocked.joined(separator: ", "))"
                print("\(unit.name)\t\(ledger.phase(unit))\tbuilder \(unit.builder)\t\(waits)\tsince \(unit.since)\t\(unit.what)")
            }
            return
        }
        guard let seat = Self.vmuxTeamClaimedSeat(files) else {
            Self.vmuxTeamRefuse("ledger: TEAM_SEAT is unset and this pane is no seat of the team; run it from a seat's pane")
        }
        guard words.count >= 2 else { Self.vmuxTeamRefuse("ledger: usage cmux team ledger <unit> <event> [hash] [proof] [note]") }
        let field: (Int) -> String = { index in
            index < words.count && !words[index].trimmingCharacters(in: .whitespaces).isEmpty ? words[index] : VmuxLedger.none
        }
        let note = words.count > 4 ? words[4...].joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ") : VmuxLedger.none
        let line = VmuxLedgerLine(when: VmuxTeamSeats.stamp(), unit: words[0], seat: seat, event: words[1], digest: field(2), proof: field(3), note: note.isEmpty ? VmuxLedger.none : note)
        try vmuxTeamRecordAndTell(line, files: files, client: client)
    }

    /// Why a seat cannot be told an order: it has no seat folder, or it is closed (`closed`,
    /// from the registry); nil when it can.
    static func vmuxTeamUntellable(_ name: String, files: VmuxTeamFiles, closed: Set<String>) -> String? {
        if !FileManager.default.fileExists(atPath: files.seatFolder(name)) { return "\(name) has no seat folder (\(files.seatFolder(name)))" }
        return closed.contains(name) ? "\(name) is a closed seat (open it again first)" : nil
    }

    /// Records one line (``vmuxTeamRecord(_:files:)``: rules and gate G1 under the team lock),
    /// then tells each seat it hands to: its order in the mailbox and a detached wake. A spec
    /// handing the unit to a seat that cannot be told is refused before anything is written; a
    /// later seat that cannot be told is logged as NOT TOLD, and the command exits 1.
    func vmuxTeamRecordAndTell(_ given: VmuxLedgerLine, files: VmuxTeamFiles, client: SocketClient) throws {
        let closed = VmuxTeamSeats.closed(registry: (try? String(contentsOfFile: files.registry, encoding: .utf8)) ?? "")
        let untellable: (String) -> String? = { Self.vmuxTeamUntellable($0, files: files, closed: closed) }
        if given.event == "spec", let (_, ledger) = try? Self.vmuxTeamLedger(files),
           let flaw = ledger.specSeats(given).lazy.compactMap(untellable).first {
            Self.vmuxTeamRefuse("\(given.unit) spec: \(flaw): nobody would move the unit")
        }
        let (line, orders) = try Self.vmuxTeamRecord(given, files: files)
        var told: [String] = []
        var missed: [String] = []
        for order in orders {
            // Unit 2: the hand-off is a journal message (exported to the mailbox), never typed.
            let tell = untellable(order.seat).map { (told: false, why: Optional($0)) }
                ?? vmuxTeamTell(order.seat, text: "LEDGER \(order.text)", from: line.seat, proof: line.proof, files: files, client: client)
            if !tell.told, let why = tell.why {
                Self.vmuxTeamAppend("\(line.when) NOT TOLD \(order.seat) \(line.unit) \(line.event): \(why)\n", to: files.wakeLog)
                missed.append("\(order.seat) (\(why))")
                continue
            }
            told.append(tell.why.map { "\(order.seat) (\($0))" } ?? order.seat)
        }
        print("LOGGED \(line.unit) \(line.event) \(line.digest); told: \(told.isEmpty ? "nobody" : told.joined(separator: ", "))")
        if !missed.isEmpty {
            print("NOT TOLD: " + missed.joined(separator: ", "))
            fflush(stdout)
            Darwin.exit(1)
        }
    }

    /// Judges and appends one line under the team lock (`team.lock`, or a named folder's
    /// `state/ledger.lock`, the scripts' own) on the snapshot caught up with the log, then
    /// rewrites the snapshot: O(new bytes + snapshot + proof bytes), no replay. Returns the line
    /// as written (a stage's note gains its proof's `sha256=`) and the orders it hands out.
    /// Exits 2 with the rule's words when refused (nothing written).
    static func vmuxTeamRecord(_ line: VmuxLedgerLine, files: VmuxTeamFiles) throws -> (line: VmuxLedgerLine, orders: [(seat: String, text: String)]) {
        var orders: [(seat: String, text: String)] = []
        var written = line
        do {
            try files.store.update { snapshot in
                var ledger = snapshot.ledger()
                if let flaw = ledger.refusal(written) ?? vmuxTeamProofFlaw(written.proof, files: files) ?? vmuxTeamProofGate(&written, ledger: ledger, files: files) {
                    vmuxTeamRefuse("\(line.unit) \(line.event): \(flaw)")
                }
                orders = ledger.apply(written)
                return VmuxTeamFolder.Rows(ledger: [written.row])
            }
        } catch {
            throw CLIError(message: "cmux team ledger: \(error)")
        }
        let clock = vmuxTeamClock()
        vmuxTeamAppend("\(clock.at)\t\(clock.boot)\t\(clock.slept)\n", to: files.state + "/clock.tsv")
        return (written, orders)
    }

    /// The file a proof field names: absolute, or from the team folder; a `:line` or `#anchor`
    /// suffix dropped.
    static func vmuxTeamProofPath(_ proof: String, files: VmuxTeamFiles) -> String {
        var path = proof
        if let hash = path.lastIndex(of: "#") { path = String(path[..<hash]) }
        if let colon = path.lastIndex(of: ":"), path[path.index(after: colon)...].allSatisfy({ $0.isNumber || $0 == "-" }) { path = String(path[..<colon]) }
        return path.hasPrefix("/") ? path : files.folder + "/" + path
    }

    /// A proof path that names nothing on this disk (from the team folder, or absolute; a
    /// `:line` or `#anchor` suffix allowed); nil when it holds or is `-`.
    static func vmuxTeamProofFlaw(_ proof: String, files: VmuxTeamFiles) -> String? {
        guard proof != VmuxLedger.none else { return nil }
        return FileManager.default.fileExists(atPath: vmuxTeamProofPath(proof, files: files)) ? nil : "proof path '\(proof)' does not exist (from the team folder, or absolute)"
    }

    /// Gate G1 for one line, on the files it names: a stage's proof file (exists, in the
    /// builder's seat or work folder, not empty, written since the unit's start), whose sha256
    /// then goes into the line's note; a clear's staged proof, whose sha256 must not have
    /// changed since staging. The flaw, or nil. O(proof bytes) for the hash, read 1 MiB at a time.
    static func vmuxTeamProofGate(_ line: inout VmuxLedgerLine, ledger: VmuxLedger, files: VmuxTeamFiles) -> String? {
        switch line.event {
        case "staged":
            let file = line.proof == VmuxLedger.none ? nil : vmuxTeamProofFile(line.proof, seat: line.seat, files: files)
            if let flaw = ledger.stageProofFlaw(line, file: file) { return flaw }
            if let hash = file?.sha256 { line.note = VmuxLedger.noting(sha256: hash, in: line.note) }
            return nil
        case "cleared":
            guard let proof = ledger.units[line.unit]?.proof else { return nil }
            return ledger.clearProofFlaw(line, current: vmuxTeamSHA256(atPath: vmuxTeamProofPath(proof, files: files)))
        default:
            return nil
        }
    }

    /// The facts gate G1 judges of a staged proof: its resolved path, size, modification time
    /// and sha256, and the builder's folders (its seat folder; its work folder when its open
    /// kept one), resolved the same way so `/tmp` and `/private/tmp` agree.
    static func vmuxTeamProofFile(_ proof: String, seat: String, files: VmuxTeamFiles) -> VmuxTeamProofFile {
        let path = vmuxTeamRealPath(vmuxTeamProofPath(proof, files: files))
        let workdir = (try? String(contentsOfFile: vmuxTeamWorkdirFile(seat, files: files), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let folders = ([files.seatFolder(seat)] + (workdir.map { $0.isEmpty ? [] : [$0] } ?? [])).map(vmuxTeamRealPath)
        let facts = try? FileManager.default.attributesOfItem(atPath: path)
        guard let facts, facts[.type] as? FileAttributeType == .typeRegular else {
            return VmuxTeamProofFile(path: path, size: nil, modified: nil, sha256: nil, folders: folders)
        }
        let size = (facts[.size] as? NSNumber)?.uint64Value ?? 0
        let modified = (facts[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return VmuxTeamProofFile(path: path, size: size, modified: modified, sha256: size > 0 ? vmuxTeamSHA256(atPath: path) : nil, folders: folders)
    }

    /// The path with every symlink resolved (`realpath`), else as given, standardized.
    static func vmuxTeamRealPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return (path as NSString).standardizingPath }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// The sha256 of a file's bytes, 64 lower-case hex digits; nil when it cannot be read.
    /// Streamed 1 MiB at a time: memory O(1 MiB) whatever the file's size.
    static func vmuxTeamSHA256(atPath path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            // `read(upToCount:)` gives nil or empty data at the end of the file, throws on a fault.
            while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        } catch {
            return nil
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Starts `cmux team deliver <seat>` detached (its own session, so the caller's pane can
    /// close), appending its result line to `state/team-wakes.log`: the nudge of a seat no hook
    /// wakes (unit 2), typed once a batch, so nothing is typed twice.
    func vmuxTeamWake(seat: String, files: VmuxTeamFiles, client: SocketClient) {
        let executable = CommandLine.arguments[0].hasPrefix("/") ? CommandLine.arguments[0] : (Bundle.main.executablePath ?? CommandLine.arguments[0])
        let script = #"log=$1; shift; exec "$@" >> "$log" 2>&1"#
        let words = ["/bin/sh", "-c", script, "vmux-team-wake", files.wakeLog, executable, "--socket", client.socketPath, "team", "deliver", seat] + files.options
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
        var pid: pid_t = 0
        let argv = words.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        if posix_spawn(&pid, "/bin/sh", nil, &attributes, argv, environ) != 0 {
            Self.vmuxTeamAppend("\(VmuxTeamSeats.stamp()) NOT WOKEN \(seat): the wake could not start\n", to: files.wakeLog)
        }
    }

    // MARK: idle and ls

    /// `cmux team idle [--minutes N]` prints one line per open seat: its verdict (`working`,
    /// `silent`, `idle`, `blocked`, `stopped`, `free`) and why. `cmux team ls [--json]` prints the
    /// same as one status record per seat: state, since, classifiedBy, parent, unit, pane, model
    /// and account, null when unknown. From the app's agent state (the Herdr status projection),
    /// for a Codex or agy seat its own hook record (``vmuxTeamHookStates(_:)``), the transcript's
    /// age and the open units. O(seats + units).
    func runVmuxTeamIdle(args: [String], files: VmuxTeamFiles, client: SocketClient, json: Bool = false) throws {
        let records = try vmuxTeamRecords(args: args, files: files, client: client)
        if json {
            print(jsonString(records))
            return
        }
        for record in records {
            print([record["seat"], record["pane"], record["state"], record["why"]].map { ($0 as? String) ?? "-" }.joined(separator: "\t"))
        }
        let (_, ledger) = try Self.vmuxTeamLedger(files)
        for line in VmuxTeamSeats.stalled(ledger: ledger, now: Self.vmuxTeamClock(), readings: Self.vmuxTeamClockReadings(files)) {
            print("STALLED\t" + line)
        }
    }

    /// This computer's clocks now: epoch, boot time, and seconds slept since boot (continuous
    /// machine time, which counts sleep, less absolute machine time, which does not).
    static func vmuxTeamClock() -> VmuxTeamSeats.ClockReading {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let ticks = Double(mach_continuous_time() &- mach_absolute_time())
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &boot, &size, nil, 0)
        return .init(at: Date().timeIntervalSince1970, boot: Double(boot.tv_sec), slept: ticks * Double(base.numer) / Double(base.denom) / 1e9)
    }

    /// The clock readings written with each ledger event (`state/clock.tsv`).
    static func vmuxTeamClockReadings(_ files: VmuxTeamFiles) -> [VmuxTeamSeats.ClockReading] {
        ((try? String(contentsOfFile: files.state + "/clock.tsv", encoding: .utf8)) ?? "").split(separator: "\n").compactMap { row in
            let cells = row.split(separator: "\t").compactMap { Double($0) }
            return cells.count == 3 ? .init(at: cells[0], boot: cells[1], slept: cells[2]) : nil
        }
    }

    /// One status record per open seat, sorted by seat name.
    func vmuxTeamRecords(args: [String], files: VmuxTeamFiles, client: SocketClient) throws -> [[String: Any]] {
        let minutes = Double(optionValue(args, name: "--minutes") ?? "") ?? 10
        let rows = (try client.sendV2(method: "system.agent_status"))["surfaces"] as? [[String: Any]] ?? []
        var states: [String: (state: String, source: String?)] = [:]
        for row in rows {
            if let surface = row["surface_id"] as? String, let state = row["state"] as? String { states[surface.uppercased()] = (state, row["source"] as? String) }
        }
        let (_, ledger) = try Self.vmuxTeamLedger(files)
        let now = Date().timeIntervalSince1970
        var records: [[String: Any]] = []
        let seats = Self.vmuxTeamSeats(files)
        // Codex and agy seats: state and transcript from their own hook record (unit 8).
        let hooks = vmuxTeamHookStates(Array(seats.values))
        for (name, seat) in seats.sorted(by: { $0.key < $1.key }) {
            let surface = Self.vmuxTeamTarget(seat).surface
            let hook = hooks[name]
            let written = (hook.map { $0.transcript.map { ($0 as NSString).expandingTildeInPath } } ?? Self.claudeTranscriptPath(surfaceId: surface))
                .flatMap { (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date }
            let owes = ledger.openUnits.filter { ledger.waitsOn($0).contains(name) }.map(\.name)
            let builds = ledger.openUnits.filter { $0.builder == name }.map(\.name)
            let app = hook.map { (state: $0.state, source: Optional("hook")) } ?? states[surface.uppercased()]
            let verdict = VmuxTeamSeats.verdict(.init(state: app?.state, quietSeconds: written.map { now - $0.timeIntervalSince1970 }, owes: owes), silentAfter: minutes * 60)
            let classifiedBy: String? = verdict.word == "silent" ? "transcript" : app?.source
            let unit = (owes + builds).first
            records.append([
                "seat": name, "pane": seat.surfaceRef, "state": verdict.word, "why": verdict.why,
                "since": written.map { VmuxTeamSeats.stamp($0) } ?? NSNull(), "classifiedBy": classifiedBy ?? NSNull(),
                "parent": seat.parent == VmuxLedger.none ? NSNull() : seat.parent, "unit": unit ?? NSNull(),
                "model": seat.model, "account": seat.account == VmuxLedger.none ? NSNull() : seat.account,
            ])
        }
        return records
    }

    // MARK: close

    /// `cmux team close <SEAT> [--force]` (gate G3): closes the seat's pane once its hand-off
    /// (HANDOFF.md, or the scripts' HANDOVER.md) is newer than its last ledger event, no open
    /// unit is built by it or waits on it, and no mailbox line waits undelivered; else refused,
    /// exit 2. A seat with an opener is closed only from the opener's pane (the team's lead once
    /// the opener is closed), the caller proven by its pane (``vmuxTeamCaller(seats:client:files:)``;
    /// TEAM-REVIEW 8). `--force` passes the hand-off, unit and mail guards, never the caller
    /// rule, and is logged in `state/team-force.log`. A pane already gone still closes the
    /// seat in the registry (TEAM-REVIEW 4).
    func runVmuxTeamClose(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        guard let seat = words.first else { Self.vmuxTeamRefuse("close: usage cmux team close <SEAT> [--force]") }
        let force = args.contains("--force")
        let seats = Self.vmuxTeamSeats(files)
        guard let entry = seats[seat] else { Self.vmuxTeamRefuse("close \(seat): not an open seat of this team") }
        var by = "-"
        if entry.parent != VmuxLedger.none || force {
            let caller = vmuxTeamCaller(seats: seats, client: client, files: files)
            by = caller.seat ?? "-"
            let lead = files.config.lead ?? files.store.readSnapshot()?.lead?.seat
            if let flaw = VmuxTeamSeats.closerRefusal(caller: caller.seat, proven: caller.proven, seat: seat, seats: seats, lead: lead, unproven: caller.why) {
                Self.vmuxTeamAppend("\(VmuxTeamSeats.stamp()) REFUSED close \(seat) by \(by): \(flaw)\n", to: files.state + "/team-refusals.log")
                Self.vmuxTeamRefuse("close \(seat): \(flaw)")
            }
        }
        let (lines, ledger) = try Self.vmuxTeamLedger(files)
        let undelivered = Self.vmuxTeamMailState(seat: seat, files: files).pending
        let guarded = VmuxTeamSeats.closeRefusal(seat: seat, lines: lines, ledger: ledger, handoff: Self.vmuxTeamHandoff(seat, files: files), undelivered: undelivered)
            ?? Self.vmuxTeamUnreadRefusal(seat: seat, entry: entry, files: files, client: client)
        if let guarded, !force { Self.vmuxTeamRefuse(guarded) }
        if force { Self.vmuxTeamAppend("\(VmuxTeamSeats.stamp()) FORCED close \(seat) by \(by): past \(guarded ?? "no guard")\n", to: files.state + "/team-force.log") }
        let (workspace, surface) = Self.vmuxTeamTarget(entry)
        // The guard above is the confirmation: the seat's agent still runs, so the app asks for force.
        var gone = ""
        do {
            _ = try client.sendV2(method: "surface.close", params: ["workspace_id": workspace, "surface_id": surface, "force": true])
        } catch where "\(error)".contains("not_found") {
            gone = "; its pane was already gone"
        }
        if !Self.vmuxTeamRegister([entry.row(event: "close", when: VmuxTeamSeats.stamp())], files: files) {
            Self.vmuxTeamAppend(entry.row(event: "close", when: VmuxTeamSeats.stamp()), to: files.registry)
        }
        print("CLOSED \(seat) (\(entry.surfaceRef)\(gone))" + (force ? "; forced past: \(guarded ?? "nothing")" : ""))
    }

    /// The seat's hand-off as gate G3 reads it: of HANDOFF.md and HANDOVER.md in its folder,
    /// the one written last (name, size, modification time); nil when neither exists.
    static func vmuxTeamHandoff(_ seat: String, files: VmuxTeamFiles) -> (name: String, size: UInt64, modified: Double)? {
        VmuxTeamSeats.handoffNames.compactMap { name -> (name: String, size: UInt64, modified: Double)? in
            guard let facts = try? FileManager.default.attributesOfItem(atPath: files.seatFolder(seat) + "/" + name) else { return nil }
            return (name, (facts[.size] as? NSNumber)?.uint64Value ?? 0, (facts[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        }.max { $0.modified < $1.modified }
    }
}
