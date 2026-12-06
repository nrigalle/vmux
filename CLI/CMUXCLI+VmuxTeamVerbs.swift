import CMUXAgentLaunch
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
    /// second open is refused instead of starting another (TEAM-REVIEW finding 5). Cost: one
    /// split, one respawn, then a poll of the hook store every 0.5 s until the brief shows.
    ///
    /// Team store (unit 1): with no configured lead, the first open from a pane makes that pane
    /// the team's lead (``VmuxTeamFolder/found(caller:stableSurfaceID:workspaceID:surfaceID:when:kind:)``);
    /// the seat is recorded with its kind, its parent (the caller, else the lead) and its
    /// automatic unit (named after it, checked by its parent), in one locked append; its stable
    /// pane id gets a `by-pane` record. `--kind` takes only `claude` until unit 8; `--cwd` sets
    /// the seat's working folder (default: the team folder, or for a store team the caller's).
    func runVmuxTeamOpen(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        let env = ProcessInfo.processInfo.environment
        guard let seat = words.first, VmuxLedger.isSeatName(seat) else { Self.vmuxTeamRefuse("open: usage cmux team open <SEAT> [--model <m> | --role <role>] [--brief <file>] [--kind claude] [--cwd <dir>]") }
        let kind = optionValue(args, name: "--kind") ?? "claude"
        guard kind == "claude" else { Self.vmuxTeamRefuse("open \(seat): --kind \(kind) is not built yet (unit 8 of the team design); claude seats only") }
        let cwd = FileManager.default.currentDirectoryPath
        let workdir = optionValue(args, name: "--cwd").map { (($0 as NSString).expandingTildeInPath as NSString).standardizingPath }.map { $0.hasPrefix("/") ? $0 : cwd + "/" + $0 }
            ?? (files.store.layout == .store ? cwd : nil)
        var isDirectory: ObjCBool = false
        if let workdir, !(FileManager.default.fileExists(atPath: workdir, isDirectory: &isDirectory) && isDirectory.boolValue) {
            Self.vmuxTeamRefuse("open \(seat): --cwd \(workdir) is not a folder")
        }
        let role = optionValue(args, name: "--role") ?? VmuxLedger.none
        var chosen = optionValue(args, name: "--model")
        if chosen == nil, role != VmuxLedger.none {
            guard let (agent, roleModel) = files.config.model(role: role) else { Self.vmuxTeamRefuse("open \(seat): role '\(role)' has no model in [models] of the team file") }
            guard agent == "claude" else { Self.vmuxTeamRefuse("open \(seat): only claude seats open here (role \(role) is \(agent))") }
            chosen = roleModel
        }
        let model = chosen ?? files.config.model(role: "default")?.model ?? "opus"
        // The brief: --brief, else the seat's own BRIEF.md (store layout), else briefs/<SEAT>.md.
        let ownBrief = files.seatFolder(seat) + "/BRIEF.md"
        let brief = optionValue(args, name: "--brief").map { (($0 as NSString).expandingTildeInPath as NSString).standardizingPath }
            .map { $0.hasPrefix("/") ? $0 : cwd + "/" + $0 }
            ?? (FileManager.default.isReadableFile(atPath: ownBrief) ? ownBrief : files.folder + "/briefs/\(seat).md")
        guard FileManager.default.isReadableFile(atPath: brief) else { Self.vmuxTeamRefuse("open \(seat): write \(brief) first") }
        guard let shim = env["CMUX_CLAUDE_WRAPPER_SHIM"], FileManager.default.isExecutableFile(atPath: shim) else {
            Self.vmuxTeamRefuse("open \(seat): no wrapper shim in this pane (CMUX_CLAUDE_WRAPPER_SHIM): the account rotation would not see the seat; run it from a Vmux pane")
        }
        if let open = Self.vmuxTeamSeats(files)[seat], (try? client.sendV2(method: "surface.input_state", params: ["surface_id": Self.vmuxTeamTarget(open).surface])) != nil {
            Self.vmuxTeamRefuse("open \(seat): it already has a pane, \(open.surfaceRef)")
        }
        if let why = Self.vmuxTeamOpenGate(files: files) { Self.vmuxTeamRefuse("open \(seat): \(why)") }
        var parent = vmuxTeamCaller(seats: Self.vmuxTeamSeats(files), client: client, files: files).seat.flatMap { VmuxLedger.isSeatName($0) ? $0 : nil } ?? VmuxLedger.none
        // Lead = the caller: a team with no configured lead gets the caller's pane as its lead
        // (a team that has one keeps it); a caller with no seat name reports to that lead.
        if files.config.lead == nil, let stable = env["CMUX_STABLE_SURFACE_ID"], VmuxTeamFolder.teamID(stableSurfaceID: stable) != nil {
            let lead = try files.store.found(caller: parent == VmuxLedger.none ? nil : parent, stableSurfaceID: stable, workspaceID: env["CMUX_WORKSPACE_ID"] ?? VmuxLedger.none,
                                             surfaceID: env["CMUX_SURFACE_ID"] ?? VmuxLedger.none, when: VmuxTeamSeats.stamp(), kind: env["CLAUDECODE"] == "1" ? "claude" : VmuxLedger.none)
            if parent == VmuxLedger.none { parent = lead }
        }
        let task = VmuxTeamFolder.task(fromBrief: (try? String(contentsOfFile: brief, encoding: .utf8)) ?? "")
        let account = try vmuxTeamAccount(seat: seat, model: model, files: files)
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
        let command = VmuxTeamLaunch.startCommand(folder: files.folder, seat: seat, model: model, prompt: prompt, account: account,
                                                  teamBin: FileManager.default.fileExists(atPath: teamBin) ? teamBin : nil, idleGate: idleGate, workdir: workdir)
        let launchedAt = Date().timeIntervalSince1970
        _ = try client.sendV2(method: "surface.respawn", params: ["workspace_id": workspace, "surface_id": surface, "command": command, "focus": false])
        guard let record = Self.vmuxTeamAwaitBrief(surface: surface, prompt: prompt, since: launchedAt, wait: Double(optionValue(args, name: "--timeout") ?? "") ?? Self.vmuxTeamLaunchWait) else {
            // The pane may well run the seat's agent: record it, so it is listed, closable, and
            // never doubled by a second open; its mailbox stays unmarked (nothing proven read).
            let live = Self.claudeSessionRecord(surfaceId: surface)
            var entry = VmuxTeamSeat(seat: seat, workspaceID: workspace, surfaceID: surface, surfaceRef: ref, stableSurfaceID: live?.stableSurfaceId ?? VmuxLedger.none,
                                     role: role, model: model, account: account?.id ?? VmuxLedger.none, session: live?.sessionId ?? VmuxLedger.none, openedAt: VmuxTeamSeats.stamp())
            entry.parent = parent
            entry.kind = kind
            let unit = Self.vmuxTeamRegisterSeat(&entry, task: task, files: files)
            print("NOT CONFIRMED \(seat) on \(ref): its transcript does not hold the brief after the wait; recorded as open, \(unit) (close it with cmux team close \(seat) once looked at)")
            Darwin.exit(1)
        }
        let process = Self.claudeSessionProcess(record)
        let real = process?.environment?[ClaudeAccountStore.chosenVariable] ?? account?.id ?? "-"
        var entry = VmuxTeamSeat(seat: seat, workspaceID: record.workspaceId, surfaceID: record.surfaceId, surfaceRef: ref, stableSurfaceID: record.stableSurfaceId ?? VmuxLedger.none,
                                 role: role, model: model, account: real, session: record.sessionId, openedAt: VmuxTeamSeats.stamp())
        entry.parent = parent
        entry.kind = kind
        // The mailbox starts delivered: the brief already went in as the first message.
        Self.vmuxTeamMarkAllRead(seat: seat, files: files)
        let unit = Self.vmuxTeamRegisterSeat(&entry, task: task, files: files)
        let repicked = account.map { $0.id != real } == true ? ", the rotation repicked \(account?.id ?? "-") to \(real)" : ""
        print("OPENED \(seat) on \(ref) (claude \(model), account \(real), session \(record.sessionId)\(repicked)); parent \(parent), \(unit); team \(files.folder)")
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
                        rows.ledger = [line.row]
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

    /// Why a new seat may not open now (the owner's disk floor, the team's memory floor), or nil.
    /// Memory as the team scripts' `mem_gate.sh` reads it: `memory_pressure`'s free percentage
    /// now and, when the team keeps `state/mem-trend.tsv`, each of its last readings.
    static func vmuxTeamOpenGate(files: VmuxTeamFiles) -> String? {
        var disk = statfs()
        let freeGiB = statfs(files.folder, &disk) == 0 ? Double(disk.f_bavail) * Double(disk.f_bsize) / 1_073_741_824 : nil
        let trendPath = files.state + "/mem-trend.tsv"
        var trend: [Int]? = []
        if FileManager.default.fileExists(atPath: trendPath) {
            trend = (try? String(contentsOfFile: trendPath, encoding: .utf8)).map { text in
                text.split(separator: "\n").suffix(files.config.memoryReadings).compactMap { row in
                    row.split(separator: "\t", omittingEmptySubsequences: false).dropFirst().first.flatMap { Double($0) }.map { Int($0) }
                }
            }
        }
        return VmuxTeamLaunch.openRefusal(liveFree: vmuxTeamFreeMemoryPercent(), trend: trend, memoryFloor: files.config.memoryFloor,
                                          freeDiskGiB: freeGiB, diskFloorGiB: files.config.diskFloorGiB)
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

    /// The account for a new seat by the team rule, or nil when the pool is off or empty (the
    /// wrapper then picks). Refuses when the pool has no account with room.
    func vmuxTeamAccount(seat: String, model: String, files: VmuxTeamFiles) throws -> ClaudeAccount? {
        let store = ClaudeAccountStore.standard()
        let pool = store.pool()
        guard !pool.isEmpty else { return nil }
        var excluded: Set<String> = []
        if let reserved = files.config.values["accounts.lead_account"], !["", "none"].contains(reserved), seat != files.config.lead { excluded.insert(reserved) }
        let picked = ClaudeAccountPicker().soonestResetWithRoom(from: pool, state: store.peekState(), now: Date().timeIntervalSince1970,
                                                               ceiling: files.config.fullUse, excluding: excluded, model: VmuxTeamLaunch.family(of: model))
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

    /// `cmux team send <SEAT> <text> [--if-idle] [--wait]`: appends `<time> from <caller> | <text>`
    /// to the seat's mailbox, then delivers (``vmuxTeamDeliver(seat:files:client:wait:)``). Exit 0
    /// only when the seat's agent proved the delivery of this line: by this delivery, or by one
    /// that ran at the same time and covered it (the read mark passed its line); else the line
    /// waits in the mailbox. `--if-idle`
    /// delivers only when the seat's turn has ended (else DEFERRED, exit 3); `--wait` then waits
    /// for the turn the message started to end (else STILL WORKING at `--timeout`, exit 3).
    func runVmuxTeamSend(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) {
        guard words.count >= 2, let seat = words.first else { Self.vmuxTeamFail("?", "usage cmux team send <SEAT> <text>") }
        let text = words.dropFirst().joined(separator: " ")
        guard !text.isEmpty, !text.contains("\n") else { Self.vmuxTeamFail(seat, "one non-empty line only") }
        guard FileManager.default.fileExists(atPath: files.seatFolder(seat)) else { Self.vmuxTeamFail(seat, "no seat folder \(files.seatFolder(seat)); nothing written") }
        let from = Self.vmuxTeamClaimedSeat(files) ?? VmuxLedger.none
        let stamp = VmuxTeamSeats.stamp()
        guard let number = Self.vmuxTeamAppendLine("\(stamp.dropFirst(11)) from \(from) | \(text)\n", to: files.mailbox(seat)) else { Self.vmuxTeamFail(seat, "cannot write \(files.mailbox(seat))") }
        let entry = Self.vmuxTeamSeats(files)[seat]
        if args.contains("--if-idle"), let entry {
            let state = Self.vmuxTeamAppStates(client: client)[Self.vmuxTeamTarget(entry).surface.uppercased()] ?? "stopped"
            if state == "working" || state == "needs-you" {
                print("\(stamp) DEFERRED \(seat): its turn has not ended (\(state)); the line waits in its mailbox")
                fflush(stdout)
                Darwin.exit(3)
            }
        }
        guard let result = vmuxTeamDeliver(seat: seat, files: files, client: client) else { Self.vmuxTeamFail(seat, "cannot take the delivery lock; line \(number) waits") }
        if result.word == "SUBMITTED" || result.mark >= number {
            let how = result.word == "SUBMITTED" ? result.detail : "line \(number) went with another delivery (read mark \(result.mark))"
            print("\(stamp) SUBMITTED \(seat): \(how)")
        } else {
            print("\(stamp) UNSUBMITTED \(seat): line \(number): \(result.detail)")
            fflush(stdout)
            Darwin.exit(1)
        }
        fflush(stdout)
        guard args.contains("--wait"), let entry else { return }
        let surface = Self.vmuxTeamTarget(entry).surface.uppercased()
        let started = Date()
        let limit = Double(optionValue(args, name: "--timeout") ?? "") ?? 600
        var sawWorking = false
        while Date().timeIntervalSince(started) < limit {
            let state = Self.vmuxTeamAppStates(client: client)[surface] ?? "stopped"
            sawWorking = sawWorking || state == "working"
            // A turn that ended before the first look shows no `working`: 5 s of grace.
            if state != "working", sawWorking || Date().timeIntervalSince(started) > 5 {
                print("\(VmuxTeamSeats.stamp()) TURN ENDED \(seat): \(state) after \(Int(Date().timeIntervalSince(started))) s")
                return
            }
            Thread.sleep(forTimeInterval: 1)
        }
        print("\(VmuxTeamSeats.stamp()) STILL WORKING \(seat) after \(Int(limit)) s")
        fflush(stdout)
        Darwin.exit(3)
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
    /// timeout is a check-in: CHECK-IN with every child's state, exit 3. One app read a second.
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
        repeat {
            let app = Self.vmuxTeamAppStates(client: client)
            now = Dictionary(uniqueKeysWithValues: children.map { ($0, app[surfaces[$0]!] ?? "stopped") })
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

    /// `cmux team deliver <SEAT>`: delivers the seat's undelivered mailbox lines; exit 0 when
    /// they were proven submitted or there were none, 1 otherwise.
    func runVmuxTeamDeliverCommand(words: [String], files: VmuxTeamFiles, client: SocketClient) {
        guard let seat = words.first else { Self.vmuxTeamFail("?", "usage cmux team deliver <SEAT>") }
        guard let result = vmuxTeamDeliver(seat: seat, files: files, client: client) else { Self.vmuxTeamFail(seat, "cannot take the delivery lock") }
        print("\(VmuxTeamSeats.stamp()) \(result.word) \(seat): \(result.detail)")
        fflush(stdout)
        if result.word == "UNSUBMITTED" { Darwin.exit(1) }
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
    /// whose next seat cannot be told is logged, says NOT TOLD and exits 1.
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
        let closed = VmuxTeamSeats.closed(registry: (try? String(contentsOfFile: files.registry, encoding: .utf8)) ?? "")
        let untellable: (String) -> String? = { name in
            if !FileManager.default.fileExists(atPath: files.seatFolder(name)) { return "\(name) has no seat folder (\(files.seatFolder(name)))" }
            return closed.contains(name) ? "\(name) is a closed seat (open it again first)" : nil
        }
        if line.event == "spec", let (_, ledger) = try? Self.vmuxTeamLedger(files),
           let flaw = ledger.specSeats(line).lazy.compactMap(untellable).first {
            Self.vmuxTeamRefuse("\(line.unit) spec: \(flaw): nobody would move the unit")
        }
        let orders = try Self.vmuxTeamRecord(line, files: files)
        var told: [String] = []
        var missed: [String] = []
        for order in orders {
            let mail = "\(String(line.when.dropFirst(11))) from \(seat) | LEDGER \(order.text) | \(line.proof)\n"
            if let why = untellable(order.seat) ?? (Self.vmuxTeamAppend(mail, to: files.mailbox(order.seat)) ? nil : "cannot write its mailbox") {
                Self.vmuxTeamAppend("\(line.when) NOT TOLD \(order.seat) \(line.unit) \(line.event): \(why)\n", to: files.wakeLog)
                missed.append("\(order.seat) (\(why))")
                continue
            }
            vmuxTeamWake(seat: order.seat, files: files, client: client)
            told.append(order.seat)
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
    /// rewrites the snapshot: O(new bytes + snapshot), no replay. The orders it hands out. Exits
    /// 2 with the rule's words when refused (nothing written).
    static func vmuxTeamRecord(_ line: VmuxLedgerLine, files: VmuxTeamFiles) throws -> [(seat: String, text: String)] {
        var orders: [(seat: String, text: String)] = []
        do {
            try files.store.update { snapshot in
                var ledger = snapshot.ledger()
                if let flaw = ledger.refusal(line) ?? vmuxTeamProofFlaw(line.proof, files: files) {
                    vmuxTeamRefuse("\(line.unit) \(line.event): \(flaw)")
                }
                orders = ledger.apply(line)
                return VmuxTeamFolder.Rows(ledger: [line.row])
            }
        } catch {
            throw CLIError(message: "cmux team ledger: \(error)")
        }
        let clock = vmuxTeamClock()
        vmuxTeamAppend("\(clock.at)\t\(clock.boot)\t\(clock.slept)\n", to: files.state + "/clock.tsv")
        return orders
    }

    /// A proof path that names nothing on this disk (from the team folder, or absolute; a
    /// `:line` or `#anchor` suffix allowed); nil when it holds or is `-`.
    static func vmuxTeamProofFlaw(_ proof: String, files: VmuxTeamFiles) -> String? {
        guard proof != VmuxLedger.none else { return nil }
        var path = proof
        if let hash = path.lastIndex(of: "#") { path = String(path[..<hash]) }
        if let colon = path.lastIndex(of: ":"), path[path.index(after: colon)...].allSatisfy({ $0.isNumber || $0 == "-" }) { path = String(path[..<colon]) }
        let full = path.hasPrefix("/") ? path : files.folder + "/" + path
        return FileManager.default.fileExists(atPath: full) ? nil : "proof path '\(proof)' does not exist (from the team folder, or absolute)"
    }

    /// Starts `cmux team deliver <seat>` detached (its own session, so the caller's pane can
    /// close), appending its result line to `state/team-wakes.log`. The same path as a send:
    /// the seat's read mark decides what is typed, so nothing is typed twice.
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
    /// the transcript's age and the open units. O(seats + units).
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
        for (name, seat) in Self.vmuxTeamSeats(files).sorted(by: { $0.key < $1.key }) {
            let surface = Self.vmuxTeamTarget(seat).surface
            let written = Self.claudeTranscriptPath(surfaceId: surface)
                .flatMap { (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date }
            let owes = ledger.openUnits.filter { ledger.waitsOn($0).contains(name) }.map(\.name)
            let builds = ledger.openUnits.filter { $0.builder == name }.map(\.name)
            let app = states[surface.uppercased()]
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

    /// `cmux team close <SEAT>`: closes the seat's pane once its HANDOVER.md is newer than its
    /// last ledger event, no open unit is built by it or waits on it, and no mailbox line waits
    /// undelivered; else refused, exit 2. A seat opened by another seat is closed only from that
    /// seat's lineage, the caller proven by its pane (``vmuxTeamCaller(seats:client:files:)``). A pane
    /// already gone still closes the seat in the registry (TEAM-REVIEW finding 4).
    func runVmuxTeamClose(words: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        guard let seat = words.first else { Self.vmuxTeamRefuse("close: usage cmux team close <SEAT>") }
        let seats = Self.vmuxTeamSeats(files)
        guard let entry = seats[seat] else { Self.vmuxTeamRefuse("close \(seat): not an open seat of this team") }
        if entry.parent != VmuxLedger.none {
            let caller = vmuxTeamCaller(seats: seats, client: client, files: files)
            let flaw = caller.seat.flatMap { name in caller.proven ? nil : "TEAM_SEAT=\(name) is not proven: this command does not run in a pane registered to \(name) or titled \(name)" }
                ?? VmuxTeamSeats.controlRefusal(caller: caller.seat, seat: seat, seats: seats)
            if let flaw {
                Self.vmuxTeamAppend("\(VmuxTeamSeats.stamp()) REFUSED close \(seat) by \(caller.seat ?? "-"): \(flaw)\n", to: files.state + "/team-refusals.log")
                Self.vmuxTeamRefuse("close \(seat): \(flaw)")
            }
        }
        let handover = files.seatFolder(seat) + "/HANDOVER.md"
        let attributes = try? FileManager.default.attributesOfItem(atPath: handover)
        let facts = attributes.map { (size: ($0[.size] as? NSNumber)?.uint64Value ?? 0, modified: ($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) }
        let (lines, ledger) = try Self.vmuxTeamLedger(files)
        let undelivered = Self.vmuxTeamMailState(seat: seat, files: files).pending
        if let flaw = VmuxTeamSeats.closeRefusal(seat: seat, lines: lines, ledger: ledger, handover: facts, undelivered: undelivered) { Self.vmuxTeamRefuse(flaw) }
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
        print("CLOSED \(seat) (\(entry.surfaceRef)\(gone))")
    }
}
