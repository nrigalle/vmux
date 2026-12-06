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
    /// caller (`TEAM_SEAT`) is recorded as its parent. Cost: one split, one respawn, then a poll
    /// of the hook store every 0.5 s until the brief shows.
    func runVmuxTeamOpen(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        let env = ProcessInfo.processInfo.environment
        guard let seat = words.first, VmuxLedger.isSeatName(seat) else { Self.vmuxTeamRefuse("open: usage cmux team open <SEAT> [--model <m> | --role <role>] [--brief <file>]") }
        let role = optionValue(args, name: "--role") ?? VmuxLedger.none
        var chosen = optionValue(args, name: "--model")
        if chosen == nil, role != VmuxLedger.none {
            guard let (agent, roleModel) = files.config.model(role: role) else { Self.vmuxTeamRefuse("open \(seat): role '\(role)' has no model in [models] of the team file") }
            guard agent == "claude" else { Self.vmuxTeamRefuse("open \(seat): only claude seats open here (role \(role) is \(agent))") }
            chosen = roleModel
        }
        let model = chosen ?? files.config.model(role: "default")?.model ?? "opus"
        let brief = optionValue(args, name: "--brief").map { (($0 as NSString).expandingTildeInPath as NSString).standardizingPath }
            .map { $0.hasPrefix("/") ? $0 : FileManager.default.currentDirectoryPath + "/" + $0 } ?? files.folder + "/briefs/\(seat).md"
        guard FileManager.default.isReadableFile(atPath: brief) else { Self.vmuxTeamRefuse("open \(seat): write \(brief) first") }
        guard let shim = env["CMUX_CLAUDE_WRAPPER_SHIM"], FileManager.default.isExecutableFile(atPath: shim) else {
            Self.vmuxTeamRefuse("open \(seat): no wrapper shim in this pane (CMUX_CLAUDE_WRAPPER_SHIM): the account rotation would not see the seat; run it from a Vmux pane")
        }
        if let open = Self.vmuxTeamSeats(files)[seat], (try? client.sendV2(method: "surface.input_state", params: ["surface_id": Self.vmuxTeamTarget(open).surface])) != nil {
            Self.vmuxTeamRefuse("open \(seat): it already has a pane, \(open.surfaceRef)")
        }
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
        let command = VmuxTeamLaunch.startCommand(folder: files.folder, seat: seat, model: model, prompt: prompt, account: account,
                                                  teamBin: FileManager.default.fileExists(atPath: teamBin) ? teamBin : nil)
        let launchedAt = Date().timeIntervalSince1970
        _ = try client.sendV2(method: "surface.respawn", params: ["workspace_id": workspace, "surface_id": surface, "command": command, "focus": false])
        guard let record = Self.vmuxTeamAwaitBrief(surface: surface, prompt: prompt, since: launchedAt, wait: Double(optionValue(args, name: "--timeout") ?? "") ?? Self.vmuxTeamLaunchWait) else {
            print("NOT CONFIRMED \(seat) on \(ref): its transcript does not hold the brief after the wait; the pane stays for a look, nothing recorded")
            Darwin.exit(1)
        }
        let process = Self.claudeSessionProcess(record)
        let real = process?.environment?[ClaudeAccountStore.chosenVariable] ?? account?.id ?? "-"
        var entry = VmuxTeamSeat(seat: seat, workspaceID: record.workspaceId, surfaceID: record.surfaceId, surfaceRef: ref, stableSurfaceID: record.stableSurfaceId ?? VmuxLedger.none,
                                 role: role, model: model, account: real, session: record.sessionId, openedAt: VmuxTeamSeats.stamp())
        entry.parent = env["TEAM_SEAT"].flatMap { VmuxLedger.isSeatName($0) ? $0 : nil } ?? VmuxLedger.none
        // The mailbox starts delivered: the brief already went in as the first message.
        _ = try? "\(VmuxTeamMailbox.lineCount((try? String(contentsOfFile: files.mailbox(seat), encoding: .utf8)) ?? ""))\n".write(toFile: files.deliveredMark(seat), atomically: true, encoding: .utf8)
        Self.vmuxTeamAppend(entry.row(event: "open", when: entry.openedAt), to: files.registry)
        let repicked = account.map { $0.id != real } == true ? ", the rotation repicked \(account?.id ?? "-") to \(real)" : ""
        print("OPENED \(seat) on \(ref) (claude \(model), account \(real), session \(record.sessionId)\(repicked))")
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
    /// to the seat's mailbox, then delivers (``vmuxTeamDeliver(seat:files:client:)``). Exit 0 only
    /// when the seat's agent proved the delivery; else the line waits in the mailbox. `--if-idle`
    /// delivers only when the seat's turn has ended (else DEFERRED, exit 3); `--wait` then waits
    /// for the turn the message started to end (else STILL WORKING at `--timeout`, exit 3).
    func runVmuxTeamSend(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) {
        guard words.count >= 2, let seat = words.first else { Self.vmuxTeamFail("?", "usage cmux team send <SEAT> <text>") }
        let text = words.dropFirst().joined(separator: " ")
        guard !text.isEmpty, !text.contains("\n") else { Self.vmuxTeamFail(seat, "one non-empty line only") }
        guard FileManager.default.fileExists(atPath: files.seatFolder(seat)) else { Self.vmuxTeamFail(seat, "no seat folder \(files.seatFolder(seat)); nothing written") }
        let from = ProcessInfo.processInfo.environment["TEAM_SEAT"].flatMap { $0.isEmpty ? nil : $0 } ?? VmuxLedger.none
        let stamp = VmuxTeamSeats.stamp()
        guard Self.vmuxTeamAppend("\(stamp.dropFirst(11)) from \(from) | \(text)\n", to: files.mailbox(seat)) else { Self.vmuxTeamFail(seat, "cannot write \(files.mailbox(seat))") }
        let entry = Self.vmuxTeamSeats(files)[seat]
        if args.contains("--if-idle"), let entry {
            let state = Self.vmuxTeamAppStates(client: client)[Self.vmuxTeamTarget(entry).surface.uppercased()] ?? "stopped"
            if state == "working" || state == "needs-you" {
                print("\(stamp) DEFERRED \(seat): its turn has not ended (\(state)); the line waits in its mailbox")
                fflush(stdout)
                Darwin.exit(3)
            }
        }
        let result = vmuxTeamDeliver(seat: seat, files: files, client: client)
        print("\(stamp) \(result.word) \(seat): \(result.detail)")
        fflush(stdout)
        if result.word != "SUBMITTED" { Darwin.exit(1) }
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
    /// has news. `any`: one child leaves `working` (ended, blocked, stopped) or the caller's own
    /// mailbox grows; `all`: no child is working; `<SEAT>`: that seat is not working. The timeout
    /// is a check-in: CHECK-IN with every child's state, exit 3. One app read a second.
    func runVmuxTeamWait(args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        let caller = ProcessInfo.processInfo.environment["TEAM_SEAT"].flatMap { $0.isEmpty ? nil : $0 }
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
        var before: [String: String]?
        repeat {
            let app = Self.vmuxTeamAppStates(client: client)
            let now = Dictionary(uniqueKeysWithValues: children.map { ($0, app[surfaces[$0]!] ?? "stopped") })
            switch mode {
            case "any":
                if let seat = children.first(where: { now[$0] != "working" && (before?[$0] ?? "working") == "working" }) {
                    print("NEWS \(seat) \(now[seat]!)")
                    return
                }
                if lines() > startLines {
                    print("MAIL \(caller ?? "-"): \(lines() - startLines) new mailbox lines")
                    return
                }
            default:
                if !now.values.contains("working") {
                    print("NEWS " + children.map { "\($0) \(now[$0]!)" }.joined(separator: ", "))
                    return
                }
            }
            before = before ?? now
            Thread.sleep(forTimeInterval: 1)
        } while Date().timeIntervalSince(started) < limit
        let app = Self.vmuxTeamAppStates(client: client)
        print("CHECK-IN after \(Int(limit)) s: " + children.map { "\($0) \(app[surfaces[$0]!] ?? "stopped")" }.joined(separator: ", "))
        fflush(stdout)
        Darwin.exit(3)
    }

    /// `cmux team deliver <SEAT>`: delivers the seat's undelivered mailbox lines; exit 0 when
    /// they were proven submitted or there were none, 1 otherwise.
    func runVmuxTeamDeliverCommand(words: [String], files: VmuxTeamFiles, client: SocketClient) {
        guard let seat = words.first else { Self.vmuxTeamFail("?", "usage cmux team deliver <SEAT>") }
        let result = vmuxTeamDeliver(seat: seat, files: files, client: client)
        print("\(VmuxTeamSeats.stamp()) \(result.word) \(seat): \(result.detail)")
        fflush(stdout)
        if result.word == "UNSUBMITTED" { Darwin.exit(1) }
    }

    /// Under the seat's delivery lock: the lines past its read mark are pointed at by one typed
    /// line; the mark moves to the last of them only when that line is proven submitted. So
    /// two deliveries never type the same lines, and a failed one leaves them pending.
    /// `NOTHING NEW`, `SUBMITTED` or `UNSUBMITTED`, with the detail.
    func vmuxTeamDeliver(seat: String, files: VmuxTeamFiles, client: SocketClient) -> (word: String, detail: String) {
        guard FileManager.default.fileExists(atPath: files.seatFolder(seat)) else { return ("UNSUBMITTED", "no seat folder \(files.seatFolder(seat))") }
        let lock = open(files.seatFolder(seat) + "/.deliver.lock", O_CREAT | O_RDWR, 0o644)
        guard lock >= 0 else { return ("UNSUBMITTED", "cannot open the delivery lock") }
        defer { close(lock) }
        flock(lock, LOCK_EX)
        defer { flock(lock, LOCK_UN) }
        let count = VmuxTeamMailbox.lineCount((try? String(contentsOfFile: files.mailbox(seat), encoding: .utf8)) ?? "")
        let delivered = VmuxTeamMailbox.mark(try? String(contentsOfFile: files.deliveredMark(seat), encoding: .utf8))
        guard let lines = VmuxTeamMailbox.pending(lineCount: count, delivered: delivered) else { return ("NOTHING NEW", "\(count) mailbox lines, all delivered") }
        guard let entry = Self.vmuxTeamSeats(files)[seat] else { return ("UNSUBMITTED", "not an open seat of this team; lines \(lines.lowerBound)-\(lines.upperBound) wait in its mailbox") }
        let tag = "t" + String(UUID().uuidString.lowercased().prefix(6))
        let typed = VmuxTeamMailbox.deliveryLine(seat: seat, mailbox: files.mailbox(seat), lines: lines, tag: tag)
        let result = vmuxTeamType(typed, entry: entry, client: client)
        guard result.submitted else { return ("UNSUBMITTED", "\(result.detail); lines \(lines.lowerBound)-\(lines.upperBound) wait in its mailbox") }
        guard (try? "\(lines.upperBound)\n".write(toFile: files.deliveredMark(seat), atomically: true, encoding: .utf8)) != nil else {
            return ("SUBMITTED", "\(result.detail); but the read mark could not be written")
        }
        return ("SUBMITTED", "lines \(lines.lowerBound)-\(lines.upperBound): \(result.detail)")
    }

    /// Types one line into the seat's agent pane, presses Enter apart, and waits for the agent's
    /// own submit event (or its transcript when the event stream is refused): the guaranteed
    /// paste of `cmux paste --submit`. Nothing is typed into a pane with no agent, a draft or a
    /// dialog.
    func vmuxTeamType(_ text: String, entry: VmuxTeamSeat, client: SocketClient) -> (submitted: Bool, detail: String) {
        let (workspace, surface) = Self.vmuxTeamTarget(entry)
        let scan = ForegroundAgentScan.snapshot(appTerminals: appTerminalNames(client: client))
        let pane = preparedPane(params: ["workspace_id": workspace, "surface_id": surface], handle: entry.surfaceRef, scan: scan, client: client)
        guard pane.verdict.isAgent else { return (false, "no agent runs in its pane \(entry.surfaceRef); nothing typed") }
        do { try refuseOverDraftOrDialog(pane, kind: .text, command: "team send", client: client) } catch { return (false, "\(error); nothing typed") }
        var cursor: Int64?
        var streamError: String?
        do { cursor = try readSubmitEvents(after: nil, client: client).latest } catch { streamError = Self.oneLine(error) }
        let sentAt = Date().timeIntervalSince1970
        do {
            _ = try client.sendV2(method: "terminal.paste", params: ["workspace_id": workspace, "surface_id": surface, "text": text, "submit_key": "none"])
        } catch {
            return (false, "the paste failed: \(error)")
        }
        pane.typedAt = Date()
        awaitGuaranteedSubmits([pane], text: text, sentAt: sentAt, cursor: cursor, streamError: streamError, client: client)
        return (!pane.failed && pane.line != nil, pane.line ?? "no result")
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
    /// hands to gets the order in its mailbox and a detached `cmux team send` (outcome in
    /// `state/team-wakes.log`). `cmux team ledger show` prints the open units.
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
        guard let seat = ProcessInfo.processInfo.environment["TEAM_SEAT"], !seat.isEmpty else {
            Self.vmuxTeamRefuse("ledger: TEAM_SEAT is unset; run it from a seat's pane")
        }
        guard words.count >= 2 else { Self.vmuxTeamRefuse("ledger: usage cmux team ledger <unit> <event> [hash] [proof] [note]") }
        let field: (Int) -> String = { index in
            index < words.count && !words[index].trimmingCharacters(in: .whitespaces).isEmpty ? words[index] : VmuxLedger.none
        }
        let note = words.count > 4 ? words[4...].joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ") : VmuxLedger.none
        let line = VmuxLedgerLine(when: VmuxTeamSeats.stamp(), unit: words[0], seat: seat, event: words[1], digest: field(2), proof: field(3), note: note.isEmpty ? VmuxLedger.none : note)
        let orders = try Self.vmuxTeamRecord(line, files: files)
        var told: [String] = []
        for order in orders {
            let mail = "\(String(line.when.dropFirst(11))) from \(seat) | LEDGER \(order.text) | \(line.proof)\n"
            guard FileManager.default.fileExists(atPath: files.seatFolder(order.seat)), Self.vmuxTeamAppend(mail, to: files.mailbox(order.seat)) else {
                FileHandle.standardError.write(Data("NOT TOLD: \(order.seat) has no seat folder\n".utf8))
                Self.vmuxTeamAppend("\(line.when) NOT TOLD \(order.seat) \(line.unit) \(line.event): no seat folder\n", to: files.wakeLog)
                continue
            }
            vmuxTeamWake(seat: order.seat, files: files, client: client)
            told.append(order.seat)
        }
        print("LOGGED \(line.unit) \(line.event) \(line.digest); told: \(told.isEmpty ? "nobody" : told.joined(separator: ", "))")
    }

    /// Judges and appends one line under `state/ledger.lock`; the orders it hands out. Exits 2
    /// with the rule's words when refused (nothing written).
    static func vmuxTeamRecord(_ line: VmuxLedgerLine, files: VmuxTeamFiles) throws -> [(seat: String, text: String)] {
        try? FileManager.default.createDirectory(atPath: files.state, withIntermediateDirectories: true)
        let lock = open(files.state + "/ledger.lock", O_CREAT | O_RDWR, 0o644)
        guard lock >= 0 else { throw CLIError(message: "cmux team ledger: cannot open the ledger lock in \(files.state)") }
        defer { close(lock) }
        flock(lock, LOCK_EX)
        defer { flock(lock, LOCK_UN) }
        var (_, ledger) = try vmuxTeamLedger(files)
        if let flaw = ledger.refusal(line) ?? vmuxTeamProofFlaw(line.proof, files: files) {
            vmuxTeamRefuse("\(line.unit) \(line.event): \(flaw)")
        }
        guard vmuxTeamAppend(line.row, to: files.ledger) else { throw CLIError(message: "cmux team ledger: cannot write \(files.ledger)") }
        let clock = vmuxTeamClock()
        vmuxTeamAppend("\(clock.at)\t\(clock.boot)\t\(clock.slept)\n", to: files.state + "/clock.tsv")
        return ledger.apply(line)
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
    /// last ledger event and no open unit is built by it or waits on it; else refused, exit 2.
    func runVmuxTeamClose(words: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        guard let seat = words.first else { Self.vmuxTeamRefuse("close: usage cmux team close <SEAT>") }
        let seats = Self.vmuxTeamSeats(files)
        guard let entry = seats[seat] else { Self.vmuxTeamRefuse("close \(seat): not an open seat of this team") }
        let caller = ProcessInfo.processInfo.environment["TEAM_SEAT"]
        if let flaw = VmuxTeamSeats.controlRefusal(caller: caller, seat: seat, seats: seats) {
            Self.vmuxTeamAppend("\(VmuxTeamSeats.stamp()) REFUSED close \(seat) by \(caller ?? "-"): \(flaw)\n", to: files.state + "/team-refusals.log")
            Self.vmuxTeamRefuse("close \(seat): \(flaw)")
        }
        let handover = files.seatFolder(seat) + "/HANDOVER.md"
        let attributes = try? FileManager.default.attributesOfItem(atPath: handover)
        let facts = attributes.map { (size: ($0[.size] as? NSNumber)?.uint64Value ?? 0, modified: ($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) }
        let (lines, ledger) = try Self.vmuxTeamLedger(files)
        if let flaw = VmuxTeamSeats.closeRefusal(seat: seat, lines: lines, ledger: ledger, handover: facts) { Self.vmuxTeamRefuse(flaw) }
        let (workspace, surface) = Self.vmuxTeamTarget(entry)
        // The guard above is the confirmation: the seat's agent still runs, so the app asks for force.
        _ = try client.sendV2(method: "surface.close", params: ["workspace_id": workspace, "surface_id": surface, "force": true])
        Self.vmuxTeamAppend(entry.row(event: "close", when: VmuxTeamSeats.stamp()), to: files.registry)
        print("CLOSED \(seat) (\(entry.surfaceRef))")
    }
}
