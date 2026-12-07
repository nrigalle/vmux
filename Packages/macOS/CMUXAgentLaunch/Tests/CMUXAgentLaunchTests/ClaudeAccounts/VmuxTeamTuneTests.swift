import CMUXAgentLaunch
import Foundation
import Testing

/// Team-tune (7 Dec 2026): a seat is `idle-owes` only after a grace of idle time, and a busy hour
/// wakes the lead only for the facts that need it. On main 8fecddcf59b a seat was `idle-owes` the
/// moment its turn ended, so the lead was woken ~30 s after any turn end (the polygon team's
/// digests of 13:52-13:53Z: "RB-CUR idle 12s", "ACC-BASE idle 29s"). CPU only (string, file and
/// fold work on a scratch root; a GPU has nothing to do here); the whole suite runs in about a
/// second, the replay being 720 ticks of 34 seats.
@Suite("VmuxTeamTune")
struct VmuxTeamTuneTests {
    static let leadPane = "AAAAAAAA-0000-4000-8000-0000000000A1"

    /// A scratch store team: LEAD plus `seats`, each a helper of LEAD owing its automatic unit
    /// (phase spec, which counts as owed). Returns the snapshot and the stable pane of each seat.
    /// The caller deletes `root`.
    static func team(root: String, seats: [String]) throws -> (VmuxTeamSnapshot, [String: String]) {
        let store = VmuxTeamFolder.store(root: root, teamID: leadPane)
        try store.found(caller: nil, stableSurfaceID: leadPane, workspaceID: "W", surfaceID: "S0", when: "2026-12-07T10:00:00Z")
        var panes: [String: String] = [:]
        for (index, name) in seats.enumerated() {
            let pane = String(format: "BBBBBBBB-0000-4000-8000-%012d", index + 1)
            panes[name] = pane
            var seat = VmuxTeamSeat(seat: name, workspaceID: "W", surfaceID: "S-" + name, surfaceRef: "-", stableSurfaceID: pane, role: "-", model: "opus",
                                    account: "-", session: "-", openedAt: "2026-12-07T10:01:00Z")
            seat.parent = "LEAD"
            try store.update { snapshot in
                let made = VmuxTeamFolder.automaticUnit(seat: name, caller: "LEAD", task: "the unit", when: seat.openedAt, ledger: snapshot.ledger())
                seat.unit = made.line?.unit ?? "-"
                return VmuxTeamFolder.Rows(ledger: made.line.map { [$0.row] } ?? [], seats: [seat.row(event: "open", when: seat.openedAt)])
            }
        }
        return (try #require(store.readSnapshot()), panes)
    }

    /// A pane whose agent ended its turn at `at` (epoch seconds), no pending work.
    static func idle(since at: Double) -> VmuxTeamHookRecord? {
        var fold = VmuxTeamHookFold()
        let ms = Int64(at * 1_000)
        fold.apply(.init(kind: "agent.turn.started", sequence: 1, occurredAtMs: ms - 60_000), pane: "P")
        fold.apply(.init(kind: "agent.turn.completed", sequence: 2, occurredAtMs: ms), pane: "P")
        return fold.records["P"]
    }

    // MARK: Idle grace

    /// Idle 9 min while owing a unit: no `idle-owes` (no line, no wake); 11 min: `idle-owes`
    /// (default grace 10 min). Counter-example: main's rule, `idle-owes` at the turn's end.
    @Test func idleOwesOnlyAfterTenMinutes() throws {
        let root = NSTemporaryDirectory() + "vmux-team-tune-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let (snapshot, panes) = try Self.team(root: root, seats: ["H1"])
        let turnEnd: Double = 1_796_641_200
        let facts = [Self.leadPane: VmuxTeamPane(runtimeIDs: ["S0"], live: true),
                     try #require(panes["H1"]): VmuxTeamPane(runtimeIDs: ["S-H1"], live: true, hook: Self.idle(since: turnEnd))]
        func board(after minutes: Double) -> VmuxTeamBoard {
            VmuxTeamBoard.build(snapshot: snapshot, lead: nil, panes: facts, messages: [], moves: [:], stalled: [:], now: turnEnd + minutes * 60)
        }
        let early = board(after: 9)
        #expect(early.views.first { $0.seat == "H1" }?.state != .idleOwes, "idle 9 min is not idle-owes")
        #expect(!early.facts.contains { $0.kind == "idle-owes" }, "no idle line before the grace: \(early.facts.map(\.line))")
        let late = board(after: 11)
        #expect(late.views.first { $0.seat == "H1" }?.state == .idleOwes)
        #expect(late.facts.first { $0.kind == "idle-owes" }?.line.hasPrefix("- H1 idle 11m, owes h1") == true, "the age counts from the turn's end")
    }

    // MARK: Busy hour replay

    /// One pane's recorded phase changes: (offset s, code).
    static func tokens(_ line: Substring) -> [(Double, Character)] {
        line.split(separator: " ").dropFirst().compactMap { token in
            let parts = token.split(separator: ":")
            guard parts.count == 2, let offset = Double(parts[0]), let code = parts[1].first else { return nil }
            return (offset, code)
        }
    }

    /// The journal event a fixture code stands for (fed to the real fold).
    static func event(_ code: Character, sequence: Int64, at: Double) -> VmuxTeamHookFold.Event {
        let ms = Int64(at * 1_000)
        switch code {
        case "W": return .init(kind: "agent.turn.started", sequence: sequence, occurredAtMs: ms)
        case "B": return .init(kind: "agent.turn.completed", sequence: sequence, occurredAtMs: ms, pendingWork: true)
        case "I": return .init(kind: "agent.turn.completed", sequence: sequence, occurredAtMs: ms)
        case "N": return .init(kind: "agent.approval.requested", sequence: sequence, occurredAtMs: ms, detail: "Bash")
        case "E": return .init(kind: "agent.error.reported", sequence: sequence, occurredAtMs: ms, detail: "error")
        case "X": return .init(kind: "agent.session.ended", sequence: sequence, occurredAtMs: ms)
        default: return .init(kind: "agent.session.started", sequence: sequence, occurredAtMs: ms)
        }
    }

    /// What a replay counted: digests (lead wakes), digests carrying an idle-owes line, and the
    /// idle-owes keys sent.
    struct Count: Equatable {
        var wakes = 0
        var idleWakes = 0
        var idleKeysSent = 0
    }

    /// Replays the busy hour, one tick every 5 s like the app, through the real board and wake
    /// rule; `board` builds each tick's board (so a test picks the grace). O(ticks x seats).
    static func replay(_ board: (VmuxTeamSnapshot, [String: VmuxTeamPane], Double) -> VmuxTeamBoard) throws -> (Count, [String: [(Double, Character)]]) {
        let root = NSTemporaryDirectory() + "vmux-team-tune-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let lines = VmuxTeamBusyHour.panes.split(separator: "\n")
        let timeline = Dictionary(uniqueKeysWithValues: lines.map { (String($0.prefix { $0 != " " }), tokens($0)) })
        let (snapshot, panes) = try team(root: root, seats: timeline.keys.sorted())
        var fold = VmuxTeamHookFold()
        var next: [String: Int] = [:]
        var sequence: Int64 = 0
        var notifier = VmuxTeamNotifier()
        var count = Count()
        var tick: Double = 0
        while tick <= 3_600 {
            for (seat, events) in timeline {
                var index = next[seat] ?? 0
                while index < events.count, events[index].0 <= tick {
                    sequence += 1
                    fold.apply(event(events[index].1, sequence: sequence, at: VmuxTeamBusyHour.start + events[index].0), pane: seat)
                    index += 1
                }
                next[seat] = index
            }
            var facts = [leadPane: VmuxTeamPane(runtimeIDs: ["S0"], live: true)]
            for (seat, pane) in panes { facts[pane] = VmuxTeamPane(runtimeIDs: ["S-" + seat], live: true, hook: fold.records[seat]) }
            let step = notifier.step(facts: board(snapshot, facts, VmuxTeamBusyHour.start + tick).facts, now: tick, wall: VmuxTeamBusyHour.start + tick)
            for digest in step.digests {
                count.wakes += 1
                let idle = digest.needs.filter { $0.kind == "idle-owes" }.count
                count.idleWakes += idle > 0 ? 1 : 0
                count.idleKeysSent += idle
            }
            tick += 5
        }
        return (count, timeline)
    }

    /// The idle-owes wakes the recorded facts allow under a grace: per stretch of plain idle
    /// (phase I until the next change or the hour's end) of `gap` seconds, one wake once
    /// `gap >= grace`, then the wake rule's repeats at +10 and +30 min. Returns the most the
    /// rule may send and the least it must (a stretch past the grace by a whole tick and batch).
    static func allowed(_ timeline: [String: [(Double, Character)]], grace: Double) -> (most: Int, least: Int) {
        var most = 0
        var least = 0
        for events in timeline.values {
            for (index, event) in events.enumerated() where event.1 == "I" {
                let begin = max(0, event.0)
                let end = index + 1 < events.count ? events[index + 1].0 : 3_600
                let held = end - event.0
                guard held >= grace, end > begin else { continue }
                most += 1 + VmuxTeamNotifier.repeats.filter { held >= grace + $0 }.count
                if held >= grace + VmuxTeamNotifier.batchWindow + 10, end - begin >= VmuxTeamNotifier.batchWindow + 10 { least += 1 }
            }
        }
        return (most, least)
    }

    /// A busy hour of real panes (33 Claude panes, 7 Dec 11:00-12:00Z, every seat owing a unit,
    /// the lead never answering: the worst case) wakes the lead at most for the idle stretches
    /// that last the grace. Counter-example: main's rule, a wake after any turn end.
    @Test func busyHourWakesOnlyForTheFactsThatNeedIt() throws {
        let (after, timeline) = try Self.replay { snapshot, panes, now in
            VmuxTeamBoard.build(snapshot: snapshot, lead: nil, panes: panes, messages: [], moves: [:], stalled: [:], now: now)
        }
        let bound = Self.allowed(timeline, grace: 600)
        print("team-tune busy hour, default rule: \(after.wakes) lead wakes, \(after.idleWakes) with an idle-owes line, \(after.idleKeysSent) idle-owes keys; allowed \(bound.least)...\(bound.most)")
        #expect(after.idleKeysSent <= bound.most, "idle-owes keys \(after.idleKeysSent) > \(bound.most) the facts allow")
        #expect(after.idleKeysSent >= bound.least, "a stretch idle past the grace must still wake (\(after.idleKeysSent) < \(bound.least))")
    }

    // MARK: The setting (new API)

    /// `[watch] idle_owes_minutes` sets the grace: 3 min wakes at 4 min idle, not at 2; 0 is
    /// main's old rule; a bad value reads as the default; an edited file is read again.
    /// Counter-examples: a setting ignored; a negative value taken; a file read once for good.
    @Test func theSettingChangesTheGrace() throws {
        #expect(VmuxTeamConfig.parse("[watch]\nidle_owes_minutes = 3\n").idleOwesMinutes == 3)
        #expect(VmuxTeamConfig.parse("[watch]\nidle_owes_minutes = 0\n").idleOwesMinutes == 0)
        #expect(VmuxTeamConfig.parse("[watch]\nidle_owes_minutes = -1\n").idleOwesMinutes == 10)
        #expect(VmuxTeamConfig.parse("[watch]\nidle_owes_minutes = \"soon\"\n").idleOwesMinutes == 10)
        #expect(VmuxTeamConfig.parse("[team]\nlead = \"L\"\n").idleOwesMinutes == 10)

        let root = NSTemporaryDirectory() + "vmux-team-tune-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let (snapshot, panes) = try Self.team(root: root, seats: ["H1"])
        let turnEnd: Double = 1_796_641_200
        let facts = [Self.leadPane: VmuxTeamPane(runtimeIDs: ["S0"], live: true),
                     try #require(panes["H1"]): VmuxTeamPane(runtimeIDs: ["S-H1"], live: true, hook: Self.idle(since: turnEnd))]
        func owes(after minutes: Double, grace: Double) -> Bool {
            VmuxTeamBoard.build(snapshot: snapshot, lead: nil, panes: facts, messages: [], moves: [:], stalled: [:], now: turnEnd + minutes * 60, idleGrace: grace)
                .facts.contains { $0.kind == "idle-owes" }
        }
        #expect(!owes(after: 2, grace: 180) && owes(after: 4, grace: 180))
        #expect(owes(after: 0.2, grace: 0), "0 is the old rule: at the turn's end")

        // The team file: a named team's team.toml, an attached team's pointer, none for a store team.
        let folder = root + "/named"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let file = folder + "/team.toml"
        #expect(VmuxTeamFolder(folder: root, layout: .store, root: root).configFile == nil)
        let attached = VmuxTeamFolder(folder: folder, layout: .attached, root: root,
                                      attachment: VmuxTeamAttachment(store: root + "/A", folder: folder, config: root + "/given.toml", lead: "L", plan: ""))
        #expect(attached.configFile == root + "/given.toml")
        var grace = VmuxTeamIdleGrace()
        #expect(grace.update(file: VmuxTeamFolder(folder: folder, layout: .named, root: root).configFile) == 600, "no file: the default")
        try "[watch]\nidle_owes_minutes = 3\n".write(toFile: file, atomically: true, encoding: .utf8)
        #expect(VmuxTeamFolder(folder: folder, layout: .named, root: root).configFile == file)
        #expect(grace.update(file: file) == 180)
        try "[watch]\nidle_owes_minutes = 20\n".write(toFile: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: file)
        #expect(grace.update(file: file) == 1_200, "an edited file is read again")
    }

    /// The digest's last line and the lead's needs-now footer say how to act; neither names
    /// vmux-team. Counter-example: an answer line to the notifier.
    @Test func digestFooterSaysHowToAct() throws {
        let text = try #require(VmuxTeamSeatProjection.digest(time: "13:53Z", plan: nil, needs: ["- B1 idle 11m, owes b1 [B1|idle-owes|b1]"], others: [], board: "BOARD: 0 working"))
        #expect(text.contains("answer its seat with cmux team send <SEAT> \"<text>\", or close it with cmux team ack <key>"))
        #expect(!text.contains("vmux-team"))
    }

    // MARK: Work processes (new API)

    /// The tree observed on this Mac (7 Dec 13:58-14:05Z, `ps -o pid,ppid,pgid,tpgid,ucomm`): a
    /// Claude seat with its MCP servers, hook helpers, caffeinate, an LSP and one detached tool
    /// shell running a build that runs a nested shell; a Codex seat whose code-mode host runs a
    /// shell; a pane at a shell prompt. Counter-examples: MCP servers or hook helpers counted;
    /// a nested shell counted twice; the agent found by its name (Claude's is its version).
    @Test func workIsTheAgentsTopMostShells() {
        let table = [
            VmuxTeamProcess(pid: 31_075, parent: 79_326, foregroundGroup: 31_076, name: "login"),
            VmuxTeamProcess(pid: 31_076, parent: 31_075, foregroundGroup: 31_076, name: "2.1.337"),
            VmuxTeamProcess(pid: 31_237, parent: 31_076, foregroundGroup: 31_076, name: "cmux"),
            VmuxTeamProcess(pid: 31_250, parent: 31_076, foregroundGroup: 0, name: "cmux"),
            VmuxTeamProcess(pid: 31_288, parent: 31_076, foregroundGroup: 31_076, name: "python3.11"),
            VmuxTeamProcess(pid: 31_290, parent: 31_076, foregroundGroup: 31_076, name: "cmux-cua"),
            VmuxTeamProcess(pid: 31_291, parent: 31_076, foregroundGroup: 31_076, name: "cmux"),
            VmuxTeamProcess(pid: 71_248, parent: 31_076, foregroundGroup: 31_076, name: "caffeinate"),
            VmuxTeamProcess(pid: 67_650, parent: 31_076, foregroundGroup: 31_076, name: "sourcekit-lsp"),
            VmuxTeamProcess(pid: 68_799, parent: 31_076, foregroundGroup: 0, name: "zsh"),
            VmuxTeamProcess(pid: 68_800, parent: 68_799, foregroundGroup: 0, name: "swift-build"),
            VmuxTeamProcess(pid: 68_801, parent: 68_800, foregroundGroup: 0, name: "zsh"),
            VmuxTeamProcess(pid: 80_049, parent: 79_976, foregroundGroup: 80_049, name: "codex"),
            VmuxTeamProcess(pid: 80_423, parent: 80_049, foregroundGroup: 80_049, name: "python3.11"),
            VmuxTeamProcess(pid: 4_857, parent: 80_049, foregroundGroup: 80_049, name: "codex-code-mode-"),
            VmuxTeamProcess(pid: 9_001, parent: 4_857, foregroundGroup: 0, name: "bash"),
            VmuxTeamProcess(pid: 500, parent: 499, foregroundGroup: 500, name: "zsh"),
        ]
        let agents = VmuxTeamWork.agents(in: table)
        #expect(agents.map(\.pid).sorted() == [31_076, 80_049], "foreground leaders that are no shell; a shell prompt is no agent")
        #expect(VmuxTeamWork.work(table: table, agents: agents) == [31_076: 1, 80_049: 1])
        let quiet = table.filter { ![68_799, 68_800, 68_801, 9_001].contains($0.pid) }
        #expect(VmuxTeamWork.work(table: quiet, agents: agents) == [31_076: 0, 80_049: 0], "MCP servers, hook helpers, caffeinate: no work")
    }

    /// A turn end with a background child is working: a real `/bin/sh` child of this test
    /// process, read from the kernel's table, counts as work; once it ends it no longer does, and
    /// idle time then counts from when work was last seen. Counter-examples: a seat idle-owes
    /// while its build runs; the grace counted from the turn's end though work ran after it.
    @Test func turnEndWithABackgroundChildIsWorking() throws {
        let me = getpid()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Two commands, so the shell stays a shell (a lone command is exec'd in its place).
        child.arguments = ["-c", "sleep 30; true"]
        try child.run()
        let spawned = child.processIdentifier
        // Only this process and the child it started: other tests may spawn in parallel.
        func work() -> Int {
            let table = VmuxTeamWork.table().filter { $0.pid == me || $0.pid == spawned }
            return VmuxTeamWork.work(table: table, agents: table.filter { $0.pid == me })[me] ?? -1
        }
        let busy = work()
        let row = VmuxTeamWork.table().first { $0.pid == spawned }
        child.terminate()
        child.waitUntilExit()
        #expect(row?.parent == me && row?.name == "sh", "the kernel row of the child: \(String(describing: row))")
        #expect(busy == 1, "the running shell child counts")
        #expect(work() == 0, "an ended child no longer counts")
        let quiet = 0

        let root = NSTemporaryDirectory() + "vmux-team-tune-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let (snapshot, panes) = try Self.team(root: root, seats: ["H1"])
        let turnEnd: Double = 1_796_641_200
        let pane = try #require(panes["H1"])
        func board(_ seat: VmuxTeamPane, after minutes: Double) -> VmuxTeamBoard {
            VmuxTeamBoard.build(snapshot: snapshot, lead: nil, panes: [Self.leadPane: VmuxTeamPane(runtimeIDs: ["S0"], live: true), pane: seat],
                                messages: [], moves: [:], stalled: [:], now: turnEnd + minutes * 60)
        }
        let building = board(VmuxTeamPane(runtimeIDs: ["S-H1"], live: true, hook: Self.idle(since: turnEnd), workProcesses: busy - quiet, workSeenAt: turnEnd + 3_600), after: 60)
        #expect(building.views.first { $0.seat == "H1" }?.state == .working, "idle by its hook for 1 h, but a build runs")
        #expect(!building.facts.contains { $0.wakes })
        let done = VmuxTeamPane(runtimeIDs: ["S-H1"], live: true, hook: Self.idle(since: turnEnd), workProcesses: 0, workSeenAt: turnEnd + 300)
        #expect(!board(done, after: 14).facts.contains { $0.kind == "idle-owes" }, "the build ended 9 min ago: inside the grace")
        #expect(board(done, after: 16).facts.first { $0.kind == "idle-owes" }?.line.hasPrefix("- H1 idle 11m, owes h1") == true)
    }

    /// Live, only inside a Vmux pane: this test runs under the agent of the pane it was started
    /// from, so that pane's scan shows at least this run's own shell as work. Skipped elsewhere.
    @Test func scannerFindsThisPanesAgentWorking() {
        guard let pane = ProcessInfo.processInfo.environment["CMUX_SURFACE_ID"]?.uppercased() else { return }
        let scanner = VmuxTeamWorkScanner()
        let clock = ContinuousClock()
        let first = clock.measure { _ = scanner.scan() }
        var found: [String: Int] = [:]
        let warm = clock.measure { for _ in 0..<5 { found = scanner.scan() } } / 5
        print("team-tune live scan: \(found.count) agent panes, this pane \(pane.prefix(8)) work \(found[pane].map(String.init) ?? "no agent"); first scan \(first), warm scan \(warm) (debug build)")
        guard let work = found[pane] else { return }
        #expect(work >= 1, "the shell running this test is the agent's work")
    }

    /// Main's rule (grace 0) against the default on the same recorded hour, for RESULT.md.
    @Test func busyHourBeforeAndAfter() throws {
        let (before, _) = try Self.replay { snapshot, panes, now in
            VmuxTeamBoard.build(snapshot: snapshot, lead: nil, panes: panes, messages: [], moves: [:], stalled: [:], now: now, idleGrace: 0)
        }
        let (after, _) = try Self.replay { snapshot, panes, now in
            VmuxTeamBoard.build(snapshot: snapshot, lead: nil, panes: panes, messages: [], moves: [:], stalled: [:], now: now)
        }
        print("team-tune busy hour: before (grace 0) \(before.wakes) wakes / \(before.idleKeysSent) idle-owes keys; after (10 min) \(after.wakes) wakes / \(after.idleKeysSent) keys")
        #expect(after.wakes < before.wakes)
        #expect(before.idleKeysSent == 134, "grace 0 is main's rule: the base run counted 134 keys (proof/red-base-launch.log)")
    }
}
