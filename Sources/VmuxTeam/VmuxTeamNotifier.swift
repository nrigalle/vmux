import CMUXAgentLaunch
import CmuxAgentJournal
import Darwin
import Foundation

// The team notifier in the app (DESIGN.md §1 App 1-2 and 5, §3 G5, §4 unit 5): one process, so
// one waker. Every 5 s it finds the teams of the open panes (their `by-pane` records), builds
// each team's board (VmuxTeamBoard: seat states from the hook tap, the panes, the message
// journal and the ledger), runs the wake rule (VmuxTeamNotifier) and acts on it:
// - reads the work processes under every pane's agent once (VmuxTeamWorkScanner) and each
//   team's `[watch] idle_owes_minutes` (VmuxTeamIdleGrace): a seat idle while its builds run
//   is working, and one is idle-owes only after that grace (team-tune, 7 Dec 2026);
// - posts each recipient's digest as ONE queued journal message (kind digest, coalesced under
//   one key per team), which the agent's own hooks deliver: a wake when it is idle, else with
//   its next prompt (F1). Nothing is typed;
// - appends the wake lines to wakes.tsv, writes the "needs you now" lines into snapshot.json
//   (the lead's hooks read them) and the seat states into board.json;
// - keeps the memory trend of a store or attached team (mem-trend.tsv in its store folder, one
//   reading a minute), which gate G2 reads as it reads a named team's;
// - relays the new MAILBOX.md lines of an attached team's Claude seats through the journal
//   (VmuxTeamMailRelay, on the scripts' own read mark): one stat a seat and tick otherwise.
// It acts only for panes that belong to a team, so a Vmux without teams pays one stat a tick.
// A detached team (its attach pointer gone) is dropped at the next tick.
// Work runs on one utility queue; the main actor is visited once a tick to list the panes.

/// The lead notifier and seat board of every team the app's panes belong to.
final class VmuxTeamCenter: @unchecked Sendable {
    static let shared = VmuxTeamCenter()

    /// Seconds between ticks; the 20 s batch window is counted in these.
    static let tickSeconds = 5
    /// The digest's sender name in the journal (never a seat name, so never an answer).
    static let senderName = "vmux-team"
    /// A missing pane counts as gone only after this many awake seconds, and only once the app
    /// has run `settleAfterLaunch` seconds: a restore recreates panes one by one.
    static let goneAfter: Double = 15
    static let settleAfterLaunch: Double = 60
    /// Seconds between two memory readings of a store team.
    static let trendEvery: Double = 60
    /// mem-trend.tsv keeps at most this many lines (rewritten to half when over).
    static let trendLines = 120

    /// A pane of the app at a tick.
    struct LivePane: Sendable {
        let stable: String
        let surface: String
        let workspace: String
    }

    /// What the center keeps of one team.
    final class Team {
        let store: VmuxTeamFolder
        /// Mailbox signature of each seat after a relay pass that settled it (attached teams).
        var mailSeen: [String: String] = [:]
        var notifier = VmuxTeamNotifier()
        var clock: VmuxTeamAwakeClock
        var wakesCover = VmuxTeamCover()
        var cursor = VmuxTeamCursor()
        /// unit -> seat -> when that seat last wrote a ledger line on it (epoch s).
        var moves: [String: [String: Double]] = [:]
        var boardViews: [VmuxTeamSeatView]?
        var lastTrend: Double = 0
        /// `[watch] idle_owes_minutes` of its team file, re-read when the file changes.
        var idleGrace = VmuxTeamIdleGrace()

        init(store: VmuxTeamFolder) {
            var loaded = VmuxTeamNotifier()
            var cover = VmuxTeamCover()
            if let read = try? VmuxTeamWakeLine.read(store.wakes, from: VmuxTeamCover()) {
                loaded.absorb(read.lines)
                cover = read.cover
            }
            self.store = store
            notifier = loaded
            wakesCover = cover
            // The awake clock resumes where the log left it: no re-wake burst after a restart.
            clock = VmuxTeamAwakeClock(resumeAt: loaded.lastAwake)
        }
    }

    private let queue = DispatchQueue(label: "com.cmuxterm.vmux-team.notifier", qos: .utility)
    // Queue-confined state.
    private var timer: DispatchSourceTimer?
    private var teams: [String: Team] = [:]
    private var runtimeByStable: [String: Set<String>] = [:]
    private var missingSince: [String: (awake: Double, wall: Double)] = [:]
    private var checkedStables: Set<String> = []
    private var byPaneStamp: Date?
    private var readings: [VmuxTeamSeats.ClockReading] = []
    private var processClock = VmuxTeamAwakeClock()
    private let launchUptime = VmuxTeamAwakeClock.uptime()
    /// Live work under each pane's agent (team-tune): one process-table read a tick, only
    /// while a team exists.
    private let workScanner = VmuxTeamWorkScanner()
    /// Stable pane id -> when work processes were last seen under its agent (epoch s).
    private var workSeen: [String: Double] = [:]

    /// Starts the tick once (app launch). Not under automated tests: they own no team.
    func start() {
        guard !SessionRestorePolicy.isRunningUnderAutomatedTests() else { return }
        queue.async { [self] in
            guard timer == nil else { return }
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now() + .seconds(Self.tickSeconds), repeating: .seconds(Self.tickSeconds), leeway: .seconds(1))
            source.setEventHandler { [weak self] in self?.requestTick() }
            source.resume()
            timer = source
        }
    }

    /// Lists the panes on the main actor, then works on the queue.
    private func requestTick() {
        Task { @MainActor in
            let panes = Self.livePanes()
            self.queue.async { self.tick(panes) }
        }
    }

    /// Every terminal pane of every main window: stable id, runtime id, workspace.
    @MainActor
    static func livePanes() -> [LivePane] {
        guard let app = AppDelegate.shared else { return [] }
        var found: [LivePane] = []
        for summary in app.listMainWindowSummaries() {
            guard let manager = app.tabManagerFor(windowId: summary.windowId) else { continue }
            for workspace in manager.tabs {
                for (id, panel) in workspace.panels where panel is TerminalPanel {
                    found.append(LivePane(stable: panel.stableSurfaceId.uuidString.uppercased(), surface: id.uuidString.uppercased(), workspace: workspace.id.uuidString))
                }
            }
        }
        return found
    }

    // MARK: Tick

    /// One tick on the queue. O(panes + teams x board).
    private func tick(_ panes: [LivePane]) {
        let uptime = VmuxTeamAwakeClock.uptime()
        let awake = processClock.advance(uptime: uptime)
        let wall = Date().timeIntervalSince1970
        recordClockReading(wall: wall)
        let root = VmuxTeamFolder.standardRoot()
        var live: [String: LivePane] = [:]
        for pane in panes {
            live[pane.stable] = live[pane.stable] ?? pane
            runtimeByStable[pane.stable, default: []].insert(pane.surface)
            missingSince[pane.stable] = nil
        }
        discoverTeams(root: root, stables: Array(live.keys))
        // `cmux team detach` removed the pointer: that team is no longer the center's.
        teams = teams.filter { $0.value.store.layout != .attached || VmuxTeamAttachment.read(store: $0.value.store.state) != nil }
        guard !teams.isEmpty else { return }
        let records = VmuxTeamHookTap.shared.records()
        let working = workScanner.scan()
        let messages = AgentMessageCenter.store.messages(limit: 2_000)
        var canonical: [String: String] = [:]
        for team in teams.values {
            let mine = messages.compactMap { message -> VmuxTeamMessage? in
                guard let given = message.team else { return nil }
                let folder = canonical[given] ?? VmuxTeamFolder.canonical(given)
                canonical[given] = folder
                guard folder == team.store.folder else { return nil }
                let failed = message.state == .failed && message.failureReason != AgentMessage.coalescedReason
                return VmuxTeamMessage(id: message.id, from: message.senderName, toPane: message.recipientSurfaceId, kind: message.kind,
                                       failure: failed ? (message.failureReason ?? "failed") : nil, at: message.createdAt.timeIntervalSince1970, body: message.body)
            }
            process(team, live: live, records: records, working: working, messages: mine, awake: awake, uptime: uptime, wall: wall)
        }
    }

    /// Finds the team of each open pane by its `by-pane` record, read again only for a pane not
    /// checked since the record folder last changed (one stat a tick otherwise).
    private func discoverTeams(root: String, stables: [String]) {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: root + "/by-pane"))?[.modificationDate] as? Date
        if stamp != byPaneStamp {
            byPaneStamp = stamp
            checkedStables = []
        }
        guard stamp != nil else { return }
        for stable in stables where !checkedStables.contains(stable) {
            checkedStables.insert(stable)
            guard let record = VmuxTeamFolder.paneRecord(root: root, stableSurfaceID: stable) else { continue }
            var store = VmuxTeamFolder.at(record.folder, root: root)
            guard teams[store.folder] == nil else { continue }
            if store.layout == .named {
                store.ledgerLead = VmuxTeamIdentity.configPath(folder: store.folder, environment: [:]).flatMap { try? VmuxTeamConfig(contentsOf: $0) }?.lead
            }
            teams[store.folder] = Team(store: store)
        }
    }

    /// One team's board, wakes, digests and files. `working`: live work processes by pane
    /// runtime id (VmuxTeamWorkScanner).
    private func process(_ team: Team, live: [String: LivePane], records: [String: VmuxTeamHookRecord], working: [String: Int], messages: [VmuxTeamMessage],
                         awake: Double, uptime: Double, wall: Double) {
        guard let snapshot = team.store.readSnapshot() else { return }
        if let read = try? VmuxTeamWakeLine.read(team.store.wakes, from: team.wakesCover) {
            if read.restarted { team.notifier = VmuxTeamNotifier() }
            team.notifier.absorb(read.lines)
            team.wakesCover = read.cover
        }
        if let delta = try? team.store.delta(since: team.cursor) {
            for line in delta.ledgerLines {
                if let at = VmuxTeamSeats.epoch(line.when) { team.moves[line.unit, default: [:]][line.seat] = at }
            }
            team.cursor = delta.cursor
        }
        let panes = paneFacts(snapshot: snapshot, live: live, records: records, working: working, awake: awake, uptime: uptime, wall: wall)
        let grace = team.idleGrace.update(file: team.store.configFile)
        let board = VmuxTeamBoard.build(snapshot: snapshot, lead: team.store.ledgerLead, panes: panes, messages: messages, moves: team.moves,
                                        stalled: stalled(snapshot.ledger(), wall: wall), now: wall, idleGrace: grace)
        let step = team.notifier.step(facts: board.facts, now: team.clock.advance(uptime: uptime), wall: wall)
        var lines = step.lines
        for digest in step.digests {
            let failure = post(digest, team: team, snapshot: snapshot, board: board, live: live, wall: wall)
            guard let failure else { continue }
            let keys = Set(digest.needs.map(\.key))
            for index in lines.indices where keys.contains(lines[index].key) && lines[index].state == "sent" { lines[index].state = "failed" }
            publish("vmux.team.wake_failed", team: team, payload: ["to": digest.to, "reason": failure])
        }
        if !lines.isEmpty { try? VmuxTeamWakeLine.append(lines, to: team.store.wakes) }
        let needs = VmuxTeamSeatProjection.needsNow(board.facts)
        if needs != snapshot.needsNow { _ = try? team.store.update(needsNow: needs) { _ in VmuxTeamFolder.Rows() } }
        writeBoard(team, views: board.views, wall: wall)
        if team.store.layout == .attached { relayMail(team, snapshot: snapshot, live: live, wall: wall) }
        if team.store.layout != .named, wall - team.lastTrend >= Self.trendEvery {
            team.lastTrend = wall
            writeTrend(team, wall: wall)
        }
    }

    /// What the app knows of each seat's pane (by stable id). A pane missing from the app is
    /// gone once missing `goneAfter` awake seconds with the app settled; before that, unknown.
    /// Its work processes: the most under any of its runtime ids' agents (nil when none found),
    /// and when work was last seen there.
    private func paneFacts(snapshot: VmuxTeamSnapshot, live: [String: LivePane], records: [String: VmuxTeamHookRecord], working: [String: Int],
                           awake: Double, uptime: Double, wall: Double) -> [String: VmuxTeamPane] {
        var result: [String: VmuxTeamPane] = [:]
        for row in snapshot.seats + [snapshot.lead].compactMap({ $0 }) where row.stableSurfaceID != VmuxLedger.none {
            let stable = row.stableSurfaceID.uppercased()
            let ids = (runtimeByStable[stable] ?? []).union([row.surfaceID.uppercased()])
            var flag: Bool? = true
            var goneSince: Double?
            if live[stable] == nil {
                let first = missingSince[stable] ?? (awake, wall)
                missingSince[stable] = first
                let settled = uptime - launchUptime >= Self.settleAfterLaunch && awake - first.awake >= Self.goneAfter
                flag = settled ? false : nil
                goneSince = first.wall
            }
            let hook = ids.compactMap { records[$0] }.max { $0.sequence < $1.sequence }
            let work = ids.compactMap { working[$0] }.max()
            if let work, work > 0 { workSeen[stable] = wall }
            result[stable] = VmuxTeamPane(runtimeIDs: ids, live: flag, goneSince: goneSince, hook: hook, workProcesses: work, workSeenAt: workSeen[stable])
        }
        return result
    }

    /// Posts one digest to its recipient's pane; nil when stored, else why not.
    private func post(_ digest: VmuxTeamNotifier.Digest, team: Team, snapshot: VmuxTeamSnapshot, board: VmuxTeamBoard, live: [String: LivePane], wall: Double) -> String? {
        let row = snapshot.seats.first { $0.seat == digest.to } ?? (snapshot.lead?.seat == digest.to ? snapshot.lead : nil)
        guard let row, let pane = live[row.stableSurfaceID.uppercased()] else { return "\(digest.to) has no open pane" }
        let time = Self.clock(wall)
        guard let text = VmuxTeamSeatProjection.digest(time: time, plan: snapshot.plan, needs: digest.needs.map(\.line), others: digest.riding.map(\.line), board: board.boardLine) else { return nil }
        // Kind digest: rendered with how to act on its lines, never "answer vmux-team" (no seat).
        let draft = AgentMessageDraft(senderName: Self.senderName, recipientSurfaceId: pane.surface, recipientWorkspaceId: pane.workspace, body: text,
                                      kind: AgentMessageTeamKind.digest, team: team.store.folder, coalesceKey: "vmux-team-digest")
        do {
            let message = try AgentMessageCenter.store.append(draft)
            publish("vmux.team.wake", team: team, payload: ["to": digest.to, "message_id": message.id, "keys": digest.needs.map(\.key), "riding": digest.riding.map(\.key)])
            return nil
        } catch {
            return String(describing: error)
        }
    }

    // MARK: Mail of an attached team

    /// Relays each Claude seat's new mailbox lines (the lead's too) to its open pane as one
    /// `mailbox` journal message, coalesced while one waits; Codex and agy seats keep their
    /// scripts' typed delivery (no hook wakes them). A seat whose mailbox did not change since
    /// a settled pass costs one stat. Outcomes go to the store's mail-relay.log.
    private func relayMail(_ team: Team, snapshot: VmuxTeamSnapshot, live: [String: LivePane], wall: Double) {
        for row in snapshot.seats + [snapshot.lead].compactMap({ $0 }) where row.kind == "claude" {
            guard let pane = live[row.stableSurfaceID.uppercased()] else { continue }
            let signature = VmuxTeamMailRelay.signature(seat: row.seat, folder: team.store.folder)
            guard signature != nil, signature != team.mailSeen[row.seat] else { continue }
            let outcome = VmuxTeamMailRelay.relay(seat: row.seat, folder: team.store.folder, now: wall) { batch in
                let draft = AgentMessageDraft(senderName: batch.sender, recipientSurfaceId: pane.surface, recipientWorkspaceId: pane.workspace, body: batch.body,
                                              kind: AgentMessageTeamKind.mailbox, team: team.store.folder, coalesceKey: "vmux-team-mailbox")
                do {
                    _ = try AgentMessageCenter.store.append(draft)
                    return nil
                } catch {
                    return String(describing: error)
                }
            }
            let line: String
            switch outcome {
            case .nothing:
                team.mailSeen[row.seat] = signature
                continue
            case .young, .busy:
                continue
            case .covered(let lines):
                team.mailSeen[row.seat] = signature
                line = "covered\t\(lines.lowerBound)-\(lines.upperBound)\tby a typed ledger wake"
            case .delivered(let batch):
                team.mailSeen[row.seat] = signature
                line = "delivered\t\(batch.lines.lowerBound)-\(batch.lines.upperBound)\tto \(pane.surface)"
                publish("vmux.team.mailbox", team: team, payload: ["seat": row.seat, "lines": "\(batch.lines.lowerBound)-\(batch.lines.upperBound)"])
            case .failed(let why):
                line = "failed\t-\t\(why)"
            }
            try? VmuxTeamWakeLine.appendText("\(VmuxTeamSeats.stamp(Date(timeIntervalSince1970: wall)))\t\(row.seat)\t\(line)\n", to: team.store.state + "/mail-relay.log")
        }
    }

    // MARK: Files

    /// board.json: the seat states, rewritten (atomic rename) only when they changed.
    private func writeBoard(_ team: Team, views: [VmuxTeamSeatView], wall: Double) {
        guard views != team.boardViews else { return }
        team.boardViews = views
        let body: [String: Any] = ["updatedAt": VmuxTeamSeats.stamp(Date(timeIntervalSince1970: wall)),
                                   "seats": views.map { view -> [String: Any] in
                                       ["seat": view.seat, "parent": view.parent, "state": view.state.rawValue, "since": VmuxTeamSeats.stamp(Date(timeIntervalSince1970: view.since)),
                                        "classifiedBy": view.classifiedBy ?? NSNull(), "why": view.why, "unit": view.unit ?? NSNull()]
                                   }]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .prettyPrinted]) else { return }
        try? data.write(to: URL(fileURLWithPath: team.store.state + "/board.json"), options: .atomic)
    }

    /// One memory reading (`kern.memorystatus_level`, the number `memory_pressure` prints as
    /// its free percentage) appended to a store team's mem-trend.tsv, which gate G2 reads.
    private func writeTrend(_ team: Team, wall: Double) {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0 else { return }
        let path = team.store.state + "/mem-trend.tsv"
        let line = "\(VmuxTeamSeats.stamp(Date(timeIntervalSince1970: wall)))\t\(level)\n"
        let old = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        let rows = old.split(separator: "\n")
        if rows.count >= Self.trendLines {
            let kept = rows.suffix(Self.trendLines / 2).joined(separator: "\n") + "\n" + line
            try? Data(kept.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        } else {
            try? VmuxTeamWakeLine.appendText(line, to: path)
        }
    }

    // MARK: Clocks

    /// One clock reading a minute (wall, boot, slept), the input VmuxTeamSeats.stalled needs to
    /// count a unit's `max=` in awake minutes.
    private func recordClockReading(wall: Double) {
        guard wall - (readings.last?.at ?? 0) >= 60 else { return }
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        let bootAt = sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 ? Double(boot.tv_sec) : 0
        let slept = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 - Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
        readings.append(VmuxTeamSeats.ClockReading(at: wall, boot: bootAt, slept: slept))
        if readings.count > 1_440 { readings.removeFirst(readings.count - 1_440) }
    }

    /// The units past `max=` (or `first=`) by awake minutes: unit -> why.
    private func stalled(_ ledger: VmuxLedger, wall: Double) -> [String: String] {
        guard let now = readings.last.map({ VmuxTeamSeats.ClockReading(at: wall, boot: $0.boot, slept: Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 - Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9) }) else { return [:] }
        var result: [String: String] = [:]
        for line in VmuxTeamSeats.stalled(ledger: ledger, now: now, readings: readings) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            result[String(line[..<colon])] = "unit " + line
        }
        return result
    }

    /// `HH:MMZ` of an epoch time.
    static func clock(_ wall: Double) -> String {
        String(VmuxTeamSeats.stamp(Date(timeIntervalSince1970: wall)).dropFirst(11).prefix(5)) + "Z"
    }

    /// Publishes a team event on the app's event bus (`cmux events --category agent`).
    private func publish(_ name: String, team: Team, payload: [String: Any]) {
        var body = payload
        body["team"] = team.store.folder
        CmuxEventBus.shared.publish(name: name, category: "agent", source: "vmux.team", payload: body)
    }
}
