import CMUXAgentLaunch
import Foundation

// MARK: - `cmux team ack|adopt|revive` (DESIGN.md §1 notifier and lead gone, §3 G5, §4 unit 5)
// Thin: the rules are VmuxTeamLifecycle's (CMUXAgentLaunch); this file gathers the facts (the
// team's files, the caller, one pane probe) and writes. Exit 0 done, 2 refused (nothing written).

extension CMUXCLI {
    /// `cmux team ack <key> [<key>...]`: answers digest lines so their wakes stop (gate G5). One
    /// `acked` line a key in wakes.tsv (one O_APPEND write), which the app's notifier reads at its
    /// next tick. Refused for a key no wake or board line has, or one another seat must answer.
    func runVmuxTeamAck(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        let text = (try? String(contentsOfFile: files.store.wakes, encoding: .utf8)) ?? ""
        let snapshot = files.store.readSnapshot()
        let lead = files.config.lead ?? snapshot?.lead?.seat
        let decided = VmuxTeamLifecycle.ack(keys: words, caller: Self.vmuxTeamClaimedSeat(files), lead: lead, lines: VmuxTeamWakeLine.parse(text),
                                            needsNow: snapshot?.needsNow ?? [], time: VmuxTeamSeats.stamp())
        if let refusal = decided.refusal { Self.vmuxTeamRefuse(refusal) }
        do { try VmuxTeamWakeLine.append(decided.lines, to: files.store.wakes) } catch {
            throw CLIError(message: "cmux team ack: cannot write \(files.store.wakes): \(error)")
        }
        for line in decided.lines { print("ACKED \(line.key) (to \(line.to))") }
    }

    /// `cmux team adopt [<team id | team folder>]`: this pane takes over a team whose lead is
    /// gone (the owner quit a lead that went wrong and asks a fresh agent in a new pane to take
    /// over). With no name, the store team whose lead was in this workspace. Refused while the
    /// lead's agent still runs in its pane, saying how to stop it (its pane may stay open), from
    /// a pane of another team, or for a named team (its lead is in its team.toml). Moves the lead
    /// row to this pane under the lead's own seat name, so every helper's parent still names it;
    /// records this pane and retires the old lead pane's record (a Claude started there later is
    /// no lead). Then prints the plan, the seats, the open units and every "needs you" line: the
    /// new lead has the team at once; its hooks and the notifier follow the lead row from now.
    func runVmuxTeamAdopt(words: [String], args: [String], files given: VmuxTeamFiles, client: SocketClient) throws {
        let env = ProcessInfo.processInfo.environment
        let stable = env["CMUX_STABLE_SURFACE_ID"].flatMap { $0.isEmpty ? nil : $0 }
        let root = given.store.root
        // The adopting pane is in no team yet: its team is named, or found by workspace, never
        // located from this pane (that would make it the lead of a new team of its own).
        var files = given
        if let name = words.first {
            files = Self.vmuxTeamStoreFiles(folder: name.hasPrefix("/") ? name : (root as NSString).appendingPathComponent(name), root: root)
        } else if optionValue(args, name: "--folder") == nil {
            files = Self.vmuxTeamStoreFiles(folder: (root as NSString).appendingPathComponent(Self.vmuxTeamAdoptTarget(root: root, workspace: env["CMUX_WORKSPACE_ID"])), root: root)
        }
        guard FileManager.default.fileExists(atPath: files.store.seats) else { Self.vmuxTeamRefuse("adopt: no team at \(files.folder) (no seats.tsv)") }
        // Caught up with both logs under the team lock (a snapshot may lag a script's append).
        let snapshot = try files.store.update { _ in VmuxTeamFolder.Rows() }
        let lead = snapshot.lead
        let probe = lead.flatMap { $0.stableSurfaceID == VmuxLedger.none && $0.surfaceID == VmuxLedger.none ? nil : Self.vmuxTeamPaneProbe($0, client: client) }
        let record = stable.flatMap { VmuxTeamFolder.paneRecord(root: root, stableSurfaceID: $0) }
        if let refusal = VmuxTeamLifecycle.adoptRefusal(lead: lead, configuredLead: files.config.lead, probe: probe, agent: lead.flatMap(vmuxTeamLiveAgent),
                                                        callerStable: stable, callerSeat: record.map { ($0.seat, $0.teamID) }) {
            Self.vmuxTeamRefuse(refusal)
        }
        guard let lead, let stable else { return }
        var row = lead
        row.workspaceID = env["CMUX_WORKSPACE_ID"] ?? VmuxLedger.none
        row.surfaceID = env["CMUX_SURFACE_ID"] ?? VmuxLedger.none
        row.surfaceRef = VmuxLedger.none
        row.stableSurfaceID = stable.uppercased()
        row.session = VmuxLedger.none
        row.kind = VmuxTeamKind.of(environment: env) ?? VmuxLedger.none
        let when = VmuxTeamSeats.stamp()
        row.openedAt = when
        let after = try files.store.update { _ in VmuxTeamFolder.Rows(seats: [row.row(event: "lead", when: when)]) }
        try files.store.recordPane(stableSurfaceID: stable, seat: lead.seat, parent: VmuxLedger.none)
        if let old = VmuxTeamFolder.paneRecord(root: root, stableSurfaceID: lead.stableSurfaceID),
           VmuxTeamFolder.canonical(old.folder) == files.folder, old.seat == lead.seat, lead.stableSurfaceID.caseInsensitiveCompare(stable) != .orderedSame {
            try? FileManager.default.removeItem(atPath: (root as NSString).appendingPathComponent("by-pane/" + lead.stableSurfaceID.uppercased()))
        }
        let seats = after.seats.map(\.seat).sorted().joined(separator: ", ")
        print("ADOPTED team \(files.store.id) as \(lead.seat): this pane leads it now\(seats.isEmpty ? "" : "; seats " + seats)")
        let pane = VmuxTeamHookPane(store: files.store, seat: lead.seat, role: .lead, parent: nil, snapshot: after)
        print(VmuxTeamHook.leadContext(pane, planText: try? String(contentsOfFile: files.store.plan, encoding: .utf8), replaced: false, environment: env))
    }

    /// A store team's files (no team file).
    static func vmuxTeamStoreFiles(folder: String, root: String) -> VmuxTeamFiles {
        VmuxTeamFiles(config: VmuxTeamConfig(values: [:]), configPath: "", store: VmuxTeamFolder.at(folder, root: root))
    }

    /// The team a bare `adopt` means: the one store team whose lead row was in this workspace;
    /// refused naming the candidates when there is none or several. O(teams).
    static func vmuxTeamAdoptTarget(root: String, workspace: String?) -> String {
        var leads: [String: VmuxTeamSeat] = [:]
        for id in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] where id != "by-pane" {
            guard let text = try? String(contentsOfFile: (root as NSString).appendingPathComponent(id + "/seats.tsv"), encoding: .utf8),
                  let lead = VmuxTeamSeats.lead(registry: text) else { continue }
            leads[id] = lead
        }
        let found = VmuxTeamLifecycle.adoptCandidates(leads: leads, workspace: workspace)
        if found.count == 1, let id = found.first { return id }
        let listed = (found.isEmpty ? leads.keys.sorted() : found).prefix(5).map { "\($0) (lead \(leads[$0]?.seat ?? "-"))" }.joined(separator: ", ")
        if found.isEmpty {
            vmuxTeamRefuse("adopt: no team was led from this workspace; name it: cmux team adopt <team id> (\(listed.isEmpty ? "no team in " + root : listed))")
        }
        vmuxTeamRefuse("adopt: several teams were led from this workspace; name one: cmux team adopt <team id> (\(listed))")
    }

    /// The lead's agent running in its pane: a session of its stable or runtime pane id whose
    /// process is alive, in the hook store of the lead's kind first, then of every other kind
    /// (unit 8: a Codex or agy lead is alive too; a lead row of a person's terminal has no kind).
    /// Nil when none runs. One locked read per kind store.
    func vmuxTeamLiveAgent(_ lead: VmuxTeamSeat) -> VmuxTeamLifecycle.LiveAgent? {
        let inPane: (ClaudeHookSessionRecord) -> Bool = { record in
            (lead.stableSurfaceID != VmuxLedger.none && record.stableSurfaceId?.caseInsensitiveCompare(lead.stableSurfaceID) == .orderedSame)
                || (lead.surfaceID != VmuxLedger.none && record.surfaceId.caseInsensitiveCompare(lead.surfaceID) == .orderedSame)
        }
        let kinds = [lead.kind].filter(VmuxTeamKind.all.contains) + VmuxTeamKind.all.filter { $0 != lead.kind }
        for kind in kinds {
            if kind == "claude", let record = Self.liveClaudeSessionRecords().first(where: inPane) {
                return VmuxTeamLifecycle.LiveAgent(session: record.sessionId, pid: Self.claudeSessionProcess(record)?.pid ?? 0)
            }
            if kind != "claude", let record = vmuxTeamKindRecords(kind).filter(inPane).max(by: { $0.updatedAt < $1.updatedAt }),
               Self.vmuxTeamRecordLives(record) {
                return VmuxTeamLifecycle.LiveAgent(session: record.sessionId, pid: Int32(record.pid ?? 0))
            }
        }
        return nil
    }

    /// `cmux team revive <SEAT> [--brief <file>]`: reopens a seat whose pane is gone, on its
    /// unit. Refused while its pane lives (only `not_found` counts as gone), or from any pane
    /// but its opener's or the lead's. Closes the seat in the registry (review 4: a gone pane
    /// closes there), writes seats/<SEAT>/REVIVE.md (why, where its notes are, its brief) and
    /// opens it again with it: same name, model, kind and work folder; the open keeps its unit.
    func runVmuxTeamRevive(words: [String], args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        guard let seat = words.first, VmuxLedger.isSeatName(seat) else { Self.vmuxTeamRefuse("revive: usage cmux team revive <SEAT> [--brief <file>]") }
        let seats = Self.vmuxTeamSeats(files)
        let row = seats[seat]
        let probe = row.map { Self.vmuxTeamPaneProbe($0, client: client) } ?? .gone
        let lead = files.config.lead ?? files.store.readSnapshot()?.lead?.seat
        let caller = vmuxTeamCaller(seats: seats, client: client, files: files).seat
        if let refusal = VmuxTeamLifecycle.reviveRefusal(seat: seat, row: row, probe: probe, caller: caller, lead: lead) { Self.vmuxTeamRefuse(refusal) }
        guard let row else { return }
        let cwd = FileManager.default.currentDirectoryPath
        let given = optionValue(args, name: "--brief").map { (($0 as NSString).expandingTildeInPath as NSString).standardizingPath }.map { $0.hasPrefix("/") ? $0 : cwd + "/" + $0 }
        let candidates = [given, files.seatFolder(seat) + "/BRIEF.md", files.folder + "/briefs/\(seat).md"].compactMap { $0 }
        guard let brief = candidates.first(where: { FileManager.default.isReadableFile(atPath: $0) }),
              let text = try? String(contentsOfFile: brief, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            Self.vmuxTeamRefuse("revive: no brief for \(seat) (tried \(candidates.joined(separator: ", "))); pass --brief <file>")
        }
        let revive = files.seatFolder(seat) + "/REVIVE.md"
        let unit = row.unit == VmuxLedger.none ? seat.lowercased() : row.unit
        do {
            try FileManager.default.createDirectory(atPath: files.seatFolder(seat), withIntermediateDirectories: true)
            try Data(VmuxTeamLifecycle.reviveBrief(seat: seat, unit: unit, folder: files.seatFolder(seat), brief: text).utf8).write(to: URL(fileURLWithPath: revive), options: .atomic)
        } catch {
            throw CLIError(message: "cmux team revive: cannot write \(revive): \(error)")
        }
        guard Self.vmuxTeamRegister([row.row(event: "close", when: VmuxTeamSeats.stamp())], files: files) else {
            throw CLIError(message: "cmux team revive: cannot close \(seat) in the registry \(files.registry)")
        }
        print("REVIVING \(seat) on unit \(unit): its pane was gone; closed in the registry, opening again with \(revive)")
        // A Codex or agy seat opened on its own default model records none (unit 8): keep it so.
        var openArgs = ["--brief", revive, "--kind", VmuxTeamKind.all.contains(row.kind) ? row.kind : "claude"]
        if row.model != VmuxLedger.none { openArgs += ["--model", row.model] }
        if let workdir = try? String(contentsOfFile: Self.vmuxTeamWorkdirFile(seat, files: files), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !workdir.isEmpty {
            openArgs += ["--cwd", workdir]
        }
        if let timeout = optionValue(args, name: "--timeout") { openArgs += ["--timeout", timeout] }
        openArgs += files.options
        try runVmuxTeamOpen(words: [seat], args: openArgs, files: files, client: client)
    }
}
