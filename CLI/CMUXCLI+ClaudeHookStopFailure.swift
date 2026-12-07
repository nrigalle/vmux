import CMUXAgentLaunch
import Foundation

extension CMUXCLI {
    func setClaudeStatus(
        client: SocketClient,
        workspaceId: String,
        surfaceId: String? = nil,
        value: String,
        icon: String,
        color: String,
        pid: Int? = nil,
        priority: Int? = nil,
        workState: AgentSidebarWorkState? = nil
    ) throws {
        // The socket tokenizer opens a quoted token at a bare ' or ", so a
        // localized value such as "Erreur d'API" would swallow every option
        // after it (--tab included) and land on the selected workspace.
        // Plain values stay bare to keep the wire format unchanged.
        let needsQuoting = value.contains { "'\"\\\n\r".contains($0) }
        let wireValue = needsQuoting ? socketQuote(value) : value
        var cmd = "set_status \(Self.claudeCodeStatusKey) \(wireValue) --icon=\(icon) --color=\(color)"
        if let priority {
            cmd += " --priority=\(priority)"
        }
        cmd += " --tab=\(workspaceId)\(socketPanelOption(surfaceId))"
        if let pid,
           ProcessInfo.processInfo.environment[agentHookRelayOriginEnvironmentKey] != "1" {
            cmd += " --pid=\(pid)"
        }
        // Every option here is `--key=value`, so none can swallow another and
        // the reader takes them from a dictionary: order on the wire does not
        // matter. This one is new and optional, so it goes last, because
        // several existing tests pin the command up to `--tab=` and a flag
        // inserted before that breaks them for no reason connected to what
        // they check. A future bare flag would not be order-independent: the
        // parser reads the next token as its value.
        if let workState {
            cmd += " --work=\(workState.rawValue)"
        }
        _ = try client.send(command: cmd)
    }

    /// Shows a turn that Claude Code ended on an API error (`StopFailure`)
    /// with the same red error treatment other agents use, so the pane never
    /// keeps a stale "Running" pill and the reason is visible at a glance.
    func setClaudeStopFailureStatus(
        _ failure: ClaudeStopFailure,
        client: SocketClient,
        workspaceId: String,
        surfaceId: String
    ) throws {
        try setClaudeStatus(
            client: client,
            workspaceId: workspaceId,
            surfaceId: surfaceId,
            value: claudeStopFailureStatusValue(failure),
            icon: "exclamationmark.triangle.fill",
            color: "#FF453A",
            priority: 100
        )
    }

    /// Notification subtitle and body for a `StopFailure` turn. The body is
    /// the API's own message so the user sees exactly what failed.
    func claudeStopFailureSummary(_ failure: ClaudeStopFailure) -> (subtitle: String, body: String) {
        let body = failure.message.map { truncate($0, maxLength: 200) } ?? String(
            localized: "agent.claude.stopFailure.body.generic",
            defaultValue: "Claude Code stopped on an API error"
        )
        return (claudeStopFailureStatusValue(failure), body)
    }

    func claudeStopFailureStatusValue(_ failure: ClaudeStopFailure) -> String {
        switch failure.reason {
        case .usageLimit:
            guard let resetsAt = failure.resetsAt else {
                return String(localized: "agent.claude.stopFailure.status.usageLimit", defaultValue: "Usage limit")
            }
            return String.localizedStringWithFormat(
                String(localized: "agent.claude.stopFailure.status.usageLimitResets", defaultValue: "Usage limit, resets %@"),
                resetsAt
            )
        case .rateLimited:
            return String(localized: "agent.claude.stopFailure.status.rateLimited", defaultValue: "Rate limited")
        case .connectionDropped:
            return String(localized: "agent.claude.stopFailure.status.connectionDropped", defaultValue: "Connection dropped")
        case .overloaded:
            return String(localized: "agent.claude.stopFailure.status.overloaded", defaultValue: "API overloaded")
        case .authentication:
            return String(localized: "agent.claude.stopFailure.status.authentication", defaultValue: "Auth error")
        case .billing:
            return String(localized: "agent.claude.stopFailure.status.billing", defaultValue: "Billing error")
        case .outputLimit:
            return String(localized: "agent.claude.stopFailure.status.outputLimit", defaultValue: "Output limit")
        case .apiError:
            return String(localized: "agent.claude.stopFailure.status.apiError", defaultValue: "API error")
        }
    }
}

// MARK: - Vmux Claude account switch (`cmux claude-account`)
//
// The logic lives in CMUXAgentLaunch/ClaudeAccounts; this is the CLI's thin part:
// - `pick` (wrapper, every Claude launch in a pane): prints the slot folder, `default`, or
//   nothing; never fails the launch.
// - `status`, `on`, `off`: the pool and the one setting (amendment D).
// - `move` (detached from the StopFailure hook): mark out, pick, respawn the pane on the new
//   account with `claude --resume`, or park it. Never types into Claude's limit menu.
extension CMUXCLI {
    /// Runs the verbs that need no app socket at start (`watch` opens its own connections).
    /// Returns false for `move`, which is given one.
    func runClaudeAccountCommandWithoutSocket(commandArgs: [String]) -> Bool {
        let store = ClaudeAccountStore.standard()
        switch commandArgs.first {
        case "pick":
            let claude = optionValue(commandArgs, name: "--claude") ?? ClaudeAccountProbe.defaultExecutable()
            guard let claude else { return true }
            let service = ClaudeAccountService(store: store, prober: ClaudeAccountProbe(executable: claude))
            // A flag read as a session id by an older wrapper is no session (install A, item 10).
            let session = ClaudeAccountService.launchSessionArgument(optionValue(commandArgs, name: "--session"))
            // The launch's model (`--model` from the wrapper, else Claude's own default), so a
            // Fable launch lands where Fable is left (the owner's rule, 6 Dec 2026).
            let environment = ProcessInfo.processInfo.environment
            let family = ClaudeAccountService.launchFamily(optionValue(commandArgs, name: "--model") ?? Self.claudeDefaultModel(environment: environment))
            if let choice = service.launchChoice(session: session, environment: environment, model: family) {
                print(choice.account.directory ?? "default")
                // Line 2, read by wrappers that know it: no account has Fable left, run Opus.
                if choice.fallsBackToOpus { print("model=\(ClaudeAccountPicker.opusModel)") }
            }
            // A launch never waits for a probe: stale readings are refreshed detached, for the
            // next launch (review round 1, P1-2).
            fflush(stdout)
            if service.hasStaleAccounts() { Self.spawnDetached(["claude-account", "refresh", "--claude", claude]) }
        case "refresh":
            let claude = optionValue(commandArgs, name: "--claude") ?? ClaudeAccountProbe.defaultExecutable()
            guard let claude else { return true }
            ClaudeAccountService(store: store, prober: ClaudeAccountProbe(executable: claude)).refreshStaleAccounts()
        case "on", "off":
            var settings = store.settings()
            settings.enabled = commandArgs.first == "on"
            do { try store.save(settings) } catch { FileHandle.standardError.write(Data("cmux claude-account: cannot save the setting\n".utf8)) }
            // Old parks never fire after a toggle (review P1-3).
            ClaudeAccountService(store: store, prober: ClaudeAccountProbe(executable: "/usr/bin/false")).clearParked()
            print("Claude account switch: \(settings.enabled ? "on" : "off")")
        case "reset":
            // `cmux claude-account reset <id> [--reason <text>]`: forget a wrong mark.
            guard let id = commandArgs.dropFirst().first(where: { !$0.hasPrefix("-") }) else {
                print("usage: cmux claude-account reset <default|1|2|...> [--reason <text>]")
                return true
            }
            let reason = optionValue(commandArgs, name: "--reason") ?? "manual"
            let done = ClaudeAccountService(store: store, prober: ClaudeAccountProbe(executable: "/usr/bin/false")).resetAccount(id, reason: reason)
            print(done ? "account \(id): reset; it is read again at the next refresh" : "account \(id): not in the pool")
        case "watch":
            runClaudeAccountWatch(commandArgs: commandArgs, store: store)
        case "drain":
            runClaudeAccountDrain(commandArgs: commandArgs, store: store)
        case "drain-check":
            runClaudeAccountDrainCheck(commandArgs: commandArgs)
        case "model-switch":
            runClaudeAccountModelSwitch(commandArgs: commandArgs, store: store)
        case "move":
            return false
        default:
            print(claudeAccountStatusText(store: store))
        }
        return true
    }

    /// One line per pool member: what is known, never a secret.
    private func claudeAccountStatusText(store: ClaudeAccountStore) -> String {
        let settings = store.settings()
        var lines = ["Claude account switch: \(settings.enabled ? "on" : "off") (\(store.root.path))"]
        let state = store.peekState()
        let now = Date().timeIntervalSince1970
        let picker = ClaudeAccountPicker()
        let time = DateFormatter()
        time.dateFormat = "EEE d MMM HH:mm"
        // Live sessions per account, from each session's own launch capture.
        let pool = store.pool()
        var sessionsByAccount: [String: Int] = [:]
        var healed = 0
        for record in Self.liveClaudeSessionRecords() {
            let process = Self.claudeSessionProcess(record)
            if process?.fromProcessTable == true { healed += 1 }
            if let id = process?.environment.flatMap({ store.account(in: $0, pool: pool) })?.id { sessionsByAccount[id, default: 0] += 1 }
        }
        for account in pool {
            let slot = state.slots[account.id] ?? ClaudeAccountSlotState()
            var parts = ["account \(account.id)"]
            if let since = slot.needsLoginSince, now < since + picker.loginRetry { parts.append("needs login") }
            if let until = slot.outUntil, now < until { parts.append("out until \(time.string(from: Date(timeIntervalSince1970: until))) (\(slot.outReason ?? "limit"))") }
            for window in slot.reading?.windows ?? [] {
                let reset = window.resetsAt.map { ", resets " + time.string(from: Date(timeIntervalSince1970: $0)) } ?? ""
                parts.append("\(window.kind) \(Int((window.utilization * 100).rounded())) %\(reset)")
            }
            if let read = slot.readAt { parts.append("read \(Int((now - read) / 60)) min ago") } else { parts.append("not read yet") }
            parts.append("\(slot.placedSinceRead) placed since")
            // Burn rate and forecast, from the kept readings.
            let engine = ClaudeAccountEngine()
            if let rate = engine.burnRate(slot, now: now) {
                parts.append(String(format: "%.1f %%/h", rate * 100))
                if let full = engine.forecastFull(slot, now: now) { parts.append("full about \(time.string(from: Date(timeIntervalSince1970: full)))") }
            }
            let live = sessionsByAccount[account.id] ?? 0
            if live > 0 { parts.append("\(live) live session\(live == 1 ? "" : "s")") }
            if engine.shouldDrain(slot, now: now) { parts.append("draining") }
            lines.append(parts.joined(separator: ", "))
        }
        // The watcher's heartbeat: the end of its last scan.
        if let text = try? String(contentsOf: store.root.appendingPathComponent("watch.alive"), encoding: .utf8),
           let last = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            lines.append("watcher: last scan \(Int(now - last)) s ago")
        } else {
            lines.append("watcher: no scan recorded")
        }
        if healed > 0 { lines.append("sessions found by their process (hook record wrong): \(healed)") }
        if !state.parked.isEmpty {
            lines.append("parked: \(state.parked.count), wake \(state.wakeAt.map { time.string(from: Date(timeIntervalSince1970: $0)) } ?? "none")")
        }
        return lines.joined(separator: "\n")
    }

    /// `cmux claude-account move --session <id> --transcript <path> --workspace <id> --surface <id>`:
    /// runs detached from the hook. Its environment is the app's hook delivery one (the app's
    /// short PATH, plus the hook event's captured variables: slot variable, `CMUX_CLAUDE_PID`,
    /// `CMUX_AGENT_LAUNCH_EXECUTABLE`), so nothing is taken from its PATH (review P1-4).
    func runClaudeAccountMove(commandArgs: [String], client: SocketClient) {
        guard let session = optionValue(commandArgs, name: "--session"),
              let transcript = optionValue(commandArgs, name: "--transcript"),
              let workspaceId = optionValue(commandArgs, name: "--workspace"),
              let surfaceId = optionValue(commandArgs, name: "--surface") else { return }
        // The connection opened at start is not used: it is dead by the time of the respawn
        // (see ``respawnClaudePane``). Only its path is kept.
        let socketPath = client.socketPath
        _ = moveClaudeSession(session: session, transcript: transcript, workspaceId: workspaceId, surfaceId: surfaceId) {
            try self.connectClient(socketPath: socketPath, explicitPassword: nil, launchIfNeeded: false)
        }
    }

    /// The account service of this process: probes with the launch's `claude`, else the one
    /// found on disk. With none, probes fail (logged) and moves still run on known readings.
    private func claudeAccountService(store: ClaudeAccountStore) -> ClaudeAccountService {
        let env = ProcessInfo.processInfo.environment
        let claude = env["CMUX_AGENT_LAUNCH_EXECUTABLE"].flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil }
            ?? ClaudeAccountProbe.defaultExecutable() ?? "/usr/bin/false"
        return ClaudeAccountService(store: store, prober: ClaudeAccountProbe(executable: claude))
    }

    /// Moves one session whose transcript ends on a real limit: mark out, pick, respawn its
    /// pane on the new account, or park it. Shared by the hook's `move` and by `watch`.
    /// - Parameter connect: Opens a new app connection; called right before each request.
    /// - Returns: What was decided (the watcher remembers an ignored record).
    /// - Parameter detachSwitch: Item 3(b) runs for minutes (it waits for `/model` and the first
    ///   reply): the watcher hands it to a detached `model-switch` process so its scan goes on;
    ///   the hook's mover, already detached, runs it itself.
    @discardableResult
    func moveClaudeSession(session: String, transcript: String, workspaceId: String, surfaceId: String, detachSwitch: Bool = false, connect: () throws -> SocketClient) -> ClaudeAccountService.FailureOutcome {
        let env = ProcessInfo.processInfo.environment
        let store = ClaudeAccountStore.standard()
        let service = claudeAccountService(store: store)
        let record = try? ClaudeHookSessionStore().lookup(sessionId: session)
        // Install A, item 4: the resume carries the model the session runs on now.
        let currentModel = ClaudeTranscriptEvidence.lastReply(transcriptLines: ClaudeUsageReader.tailLines(ofFileAt: transcript))?.model
        let resume = claudeResumeCommand(session: session, record: record, message: ClaudeAccountService.movedMessage, model: currentModel)
        // Item 3(b): team seats and leads switch model in place on a model-only limit.
        let inPlace = Self.teamInPlaceModel(workspaceId: workspaceId, stableSurfaceId: record?.stableSurfaceId)
        // The account the failed process really used: its launch capture (live run 1: a
        // mover run outside the hook path blamed the default login for slot 1's limit).
        // The process table first (14 Nov 2026: a record that kept the old account after a
        // move blamed account 2 for account 4's limit), then the record's capture.
        let failedEnvironment = ClaudeAccountStore.failedProcessEnvironment(
            captured: record.flatMap { Self.claudeSessionProcess($0) }?.environment ?? record?.launchCommand.map { $0.environment ?? [:] }, event: env
        )
        let account = failedEnvironment.flatMap { store.account(in: $0, pool: store.pool()) }
        // The model the session was launched with: a Fable launch now on Opus wants Fable back.
        let launchModel = record?.launchCommand.flatMap { ClaudeAccountAdoption.launchModel(arguments: $0.arguments) }
        let wantsFable = ClaudeAccountService.launchFamily(launchModel) == ClaudeAccountPicker.fableFamily
        // When the process that runs the session now started: an older failure record is
        // another process's (6 Dec 2026: default's limit charged to slot 1 after a relaunch).
        let processStart = (record.flatMap { Self.claudeSessionProcess($0) }?.pid)
            .flatMap { ClaudeAccountProcessIdentity.startSeconds(of: $0) }.map(Double.init)
        // A parked session wakes on the model it wants (its Fable launch), or on Opus when the
        // wake finds no account with Fable left (rule 2).
        let parkResume = wantsFable ? claudeResumeCommand(session: session, record: record, message: ClaudeAccountService.movedMessage, model: launchModel) : resume
        let opusResume = claudeResumeCommand(session: session, record: record, message: ClaudeAccountService.movedMessage, model: ClaudeAccountPicker.opusModel)
        let parking = ClaudeParkedSession(session: session, from: account?.id ?? "?", workspaceID: workspaceId, surfaceID: surfaceId, command: parkResume, at: Date().timeIntervalSince1970, opusCommand: opusResume)
        // The hook can run before Claude flushed the failed record: look again for 5 s.
        var outcome = service.handleFailure(transcriptPath: transcript, session: session, environment: failedEnvironment, parking: parking, inPlaceModel: inPlace, processStart: processStart, launchModel: launchModel)
        for _ in 0..<5 where outcome == .ignored("no failed turn at the end of the transcript") {
            Thread.sleep(forTimeInterval: 1)
            outcome = service.handleFailure(transcriptPath: transcript, session: session, environment: failedEnvironment, parking: parking, inPlaceModel: inPlace, processStart: processStart, launchModel: launchModel)
        }
        switch outcome {
        case let .switchModel(recordID, account, model):
            let job = ClaudeModelSwitchJob(recordID: recordID, session: session, transcript: transcript, workspaceId: workspaceId, surfaceId: surfaceId, model: model, account: account.id)
            if detachSwitch {
                Self.spawnDetached(["claude-account", "model-switch"] + job.arguments)
            } else {
                runClaudeModelSwitch(job, connect: connect)
            }
        case let .move(recordID, target):
            // The owner's rule 2: no account has Fable left, so the move also switches to Opus.
            let switched = service.movedModel(recordID: recordID)
            let movedResume = switched == nil ? resume : claudeResumeCommand(session: session, record: record, message: ClaudeAccountService.movedMessage, model: switched)
            guard let resume = movedResume else {
                service.finishMove(recordID: recordID, error: "no plain claude resume for this launch")
                return outcome
            }
            // Respawn only the pane that still runs this session (review P1-3): the session's
            // hook record names its process (pid and start time) and still places it in this
            // pane. `CMUX_CLAUDE_PID` here may be the caller's own Claude (live run 1).
            let current = try? ClaudeHookSessionStore().lookup(sessionId: session)
            // The process table's Claude for this session in this pane, else the record's.
            let claudePID = (current ?? record).flatMap { Self.claudeSessionProcess($0) }?.pid ?? ClaudeAccountProcessIdentity.failedProcessPID(
                recordPID: (current?.pid ?? record?.pid).map { Int32($0) },
                recordStartSeconds: current?.pid == nil ? record?.pidStartSeconds : current?.pidStartSeconds,
                eventPID: env["CMUX_CLAUDE_PID"].flatMap(Int32.init),
                startSeconds: ClaudeAccountProcessIdentity.startSeconds(of:)
            )
            guard let claudePID, current?.surfaceId.caseInsensitiveCompare(surfaceId) == .orderedSame else {
                service.finishMove(recordID: recordID, error: "pane no longer runs the session")
                return outcome
            }
            // Only that process's own descendants are reported as left running.
            let children = Self.descendantPIDs(of: claudePID)
            do {
                // A retry after a park can pick the account the session already had.
                let text = ClaudeAccountMoveCommand.resume(resume, from: account?.id, to: target)
                try respawnClaudePane(workspaceId: workspaceId, surfaceId: surfaceId, resume: text, on: target, connect: connect)
                service.finishMove(recordID: recordID, error: nil)
            } catch {
                // The app's own reason, one line (live run 2 logged only "respawn refused").
                let reason = String(describing: error).split(whereSeparator: \.isNewline).joined(separator: " ").prefix(200)
                // A reply can be lost after the app acted: if the failed process ended, the
                // pane was respawned, and a second respawn would kill the resumed session.
                if Self.processEnds(claudePID, within: 5) {
                    store.log([ClaudeAccountEvent("move-reply-lost", [("session", session), ("reason", String(reason)), ("note", "old process ended: taken as moved")])])
                    service.finishMove(recordID: recordID, error: nil)
                } else {
                    service.finishMove(recordID: recordID, error: "respawn refused: \(reason)")
                }
                return outcome
            }
            // The old Claude's tool processes run in their own group and can outlive it (step 0):
            // they are reported, never killed, since a background job may be wanted.
            Thread.sleep(forTimeInterval: 3)
            let alive = children.filter { kill($0, 0) == 0 }
            if !alive.isEmpty {
                store.log([ClaudeAccountEvent("left-running", [("session", session), ("pids", alive.map(String.init).joined(separator: ","))])])
            }
        case let .parked(_, wakeAt, slot):
            let time = DateFormatter()
            time.dateFormat = "HH:mm"
            let next = wakeAt.map { time.string(from: Date(timeIntervalSince1970: $0)) } ?? "?"
            let text = String.localizedStringWithFormat(
                String(localized: "agent.claude.accountSwitch.allOut", defaultValue: "All Claude accounts out, next reset %@ (account %@)"),
                next, slot ?? "?"
            )
            if let client = try? connect() {
                try? setClaudeStatus(client: client, workspaceId: workspaceId, surfaceId: surfaceId, value: text, icon: "hourglass", color: "#FF9F0A", priority: 100)
                client.close()
            }
        case .ignored, .alreadyDecided:
            break
        }
        return outcome
    }

    /// The app's `bin` folder, put first on the moved session's PATH: from the app's own
    /// variable, else this CLI's folder when it runs from inside an app bundle. A CLI copy
    /// kept elsewhere (the watcher's, under `~/.vmux`) must never shadow the app's `cmux`.
    static func claudeAccountAppBin(environment env: [String: String]) -> String? {
        let cli = env["CMUX_BUNDLED_CLI_PATH"].flatMap { $0.isEmpty ? nil : $0 }
            ?? Bundle.main.executablePath.flatMap { $0.contains(".app/Contents/") ? $0 : nil }
        return cli.map { ($0 as NSString).deletingLastPathComponent }
    }

    /// Sends one `surface.respawn` on a connection opened for it, never on an older one.
    /// Cause of "respawn refused: Failed to write to socket (Broken pipe, errno 32)" (12 Nov
    /// 2026, 18:29 and 18:40): the app closes a client that stays idle about 2 s (measured:
    /// served at 1.8 s, broken pipe at 2.5 s), and the mover's probes take 2 to 4 s between
    /// the connection made at start and this request. A failed connect or write did not
    /// reach the app, so it is tried again (3 times, 1 s apart); any later error is not, since
    /// the app may have acted on it.
    private func respawnClaudePane(workspaceId: String, surfaceId: String, resume: String, on target: ClaudeAccount, connect: () throws -> SocketClient) throws {
        var lastError: Error = CLIError(message: "no connection")
        for attempt in 0..<3 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 1) }
            let client: SocketClient
            do { client = try connect() } catch {
                lastError = error
                continue
            }
            defer { client.close() }
            do {
                _ = try client.sendV2(method: "surface.respawn", params: [
                    "workspace_id": workspaceId,
                    "surface_id": surfaceId,
                    "command": ClaudeAccountMoveCommand.startCommand(resume: resume, on: target),
                    // A tmux-backed pane runs this text itself: it carries the account too.
                    "tmux_start_command": ClaudeAccountMoveCommand.innerCommand(resume: resume, on: target),
                    // A move in a background pane must never take the person's focus.
                    "focus": false,
                ])
                return
            } catch {
                lastError = error
                let text = String(describing: error)
                guard text.contains("Failed to write") || text.contains("errno 32") else { throw error }
            }
        }
        throw lastError
    }

    /// Whether a process ends within `seconds` (looked at twice a second).
    private static func processEnds(_ pid: Int32, within seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if ClaudeAccountProcessIdentity.startSeconds(of: pid) == nil { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return ClaudeAccountProcessIdentity.startSeconds(of: pid) == nil
    }

    // MARK: Watcher (`cmux claude-account watch`)
    //
    // The stopgap until the switch runs inside Vmux: one long-lived process that looks at
    // every live Claude session of every workspace and hands a session at a real limit to
    // the mover above. It replaces watch.sh (12 Nov 2026), whose failures it removes:
    // - the limit is read as the mover reads it (last main-thread reply of the transcript),
    //   not as "rejected in the last 6 lines";
    // - no per-session cooldown: a record is acted on once, by its id; a refused respawn is
    //   tried again by the engine's bounded retry;
    // - sessions come from the hook store, whatever their workspace;
    // - parked sessions are woken here (the app's wake is not installed);
    // - one watcher at a time: a kernel lock held for the process's life.

    /// `cmux claude-account watch [--period <seconds>] [--once]`. Needs `CMUX_SOCKET_PATH`
    /// (and, outside a Vmux pane, `CMUX_SOCKET_CAPABILITY`). While `watch.pause` exists in
    /// the accounts folder it keeps running and does nothing.
    func runClaudeAccountWatch(commandArgs: [String], store: ClaudeAccountStore) {
        guard let socketPath = ProcessInfo.processInfo.environment["CMUX_SOCKET_PATH"], !socketPath.isEmpty else {
            FileHandle.standardError.write(Data("cmux claude-account watch: CMUX_SOCKET_PATH is not set\n".utf8))
            return
        }
        let period = max(2, optionValue(commandArgs, name: "--period").flatMap(Double.init) ?? 10)
        let once = commandArgs.contains("--once")
        try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        // Never two watchers: a second one waits here until the first one's process ends.
        let lock = open(store.root.appendingPathComponent("watch.lock").path, O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { return }
        if flock(lock, LOCK_EX | LOCK_NB) != 0 {
            store.log([ClaudeAccountEvent("watch-waiting", [("pid", String(getpid())), ("reason", "another watcher holds the lock")])])
            while flock(lock, LOCK_EX) != 0 { if errno != EINTR { return } }
        }
        store.log([ClaudeAccountEvent("watch-start", [("pid", String(getpid())), ("period", String(Int(period))), ("socket", socketPath)])])
        let connect = { try self.connectClient(socketPath: socketPath, explicitPassword: nil, launchIfNeeded: false) }
        let pause = store.root.appendingPathComponent("watch.pause").path
        var ignored: Set<String> = []
        var socketState = ""
        while true {
            // One pass per pool: this loop never returns, so without it nothing a pass
            // autoreleases is ever freed. Each pass reads every live transcript's 1 MiB tail
            // (NSData) and parses JSON; on 7 Dec 2026 the launchd watcher grew about 7 GB an
            // hour (heap: one more 1 MiB NSConcreteData per session per scan). The pool bounds
            // memory to one pass. Test: tests/test_claude_account_watch_memory.py.
            autoreleasepool {
                if !FileManager.default.fileExists(atPath: pause) {
                    // The app's answer to a ping, logged when it changes (denied: the capability
                    // in watch.env is no longer valid; down: Vmux is not running).
                    let state = Self.claudeAccountSocketState(connect)
                    if state != socketState {
                        store.log([ClaudeAccountEvent("watch-socket", [("state", state)])])
                        socketState = state
                    }
                    scanClaudeSessions(store: store, connect: connect, ignored: &ignored)
                }
                // Heartbeat: the time of the last finished scan, for `status` and for a check.
                Self.beatClaudeWatch(store)
            }
            if once { break }
            Thread.sleep(forTimeInterval: period)
        }
    }

    /// One scan: every live Claude session at a pending limit goes to the mover, then the
    /// parked sessions whose wake time came are restarted.
    /// - Parameter ignored: Records the mover refused to act on (unknown account, switch
    ///   off); kept for this process's life so they are not logged at every scan.
    private func scanClaudeSessions(store: ClaudeAccountStore, connect: () throws -> SocketClient, ignored: inout Set<String>) {
        let service = claudeAccountService(store: store)
        guard !store.pool().isEmpty else { return }
        Self.adoptUnhookedClaudeSessions(store: store)
        let records = Self.liveClaudeSessionRecords()
        // Install A: the steps that only fix the state come first; none of them types anything.
        Self.refreshVmuxTeams(records)
        Self.dropParkedSessionsThatRan(records, store: store, service: service)
        Self.observeLiveClaudeReplies(records, store: store, service: service)
        for record in records {
            // Item 3(b): a team seat's model-only limit is also pending when an older tool parked
            // it, if the switch can happen (fix round 1, P2-3).
            let inPlace = Self.teamInPlaceModel(workspaceId: record.workspaceId, stableSurfaceId: record.stableSurfaceId)
            guard let transcript = record.transcriptPath,
                  let failure = service.pendingFailure(transcriptPath: transcript, inPlaceModel: inPlace),
                  !ignored.contains(failure.recordID) else { continue }
            store.log([ClaudeAccountEvent("watch-move", [("session", record.sessionId), ("surface", record.surfaceId), ("record", failure.recordID)])])
            let outcome = moveClaudeSession(session: record.sessionId, transcript: transcript, workspaceId: record.workspaceId, surfaceId: record.surfaceId, detachSwitch: true, connect: connect)
            if case .ignored = outcome { ignored.insert(failure.recordID) }
            Self.beatClaudeWatch(store)
        }
        drainClaudeSessions(store: store, service: service, connect: connect)
        Self.beatClaudeWatch(store)
        guard let woken = service.wakeIfDue() else { return }
        for (entry, target) in woken {
            // Only a pane that still runs the parked session is restarted (review P1-3).
            let current = try? ClaudeHookSessionStore().lookup(sessionId: entry.session)
            // With no record left (a late SessionEnd of the replaced process removed it), the
            // process table still tells that this pane runs the parked session.
            let inPane = Self.claudeProcess(session: entry.session, surfaceID: entry.surfaceID ?? "") != nil
            let running = inPane || current.flatMap { Self.claudeSessionProcess($0) } != nil
            let paneSession = inPane || current?.surfaceId.caseInsensitiveCompare(entry.surfaceID ?? "") == .orderedSame ? entry.session : nil
            // A wake with no Fable left anywhere runs the Opus resume (the owner's rule 2); an
            // entry parked by an older tool has none and resumes as parked.
            let command = entry.wokenOnOpus == true ? entry.opusCommand ?? entry.command : entry.command
            guard entry.mayRespawn(paneSession: paneSession, agentRunning: running),
                  let resume = command, let workspaceId = entry.workspaceID, let surfaceId = entry.surfaceID else {
                service.finishWake(session: entry.session, on: target, error: "pane no longer runs the session")
                continue
            }
            do {
                let text = ClaudeAccountMoveCommand.resume(resume, from: entry.from, to: target)
                try respawnClaudePane(workspaceId: workspaceId, surfaceId: surfaceId, resume: text, on: target, connect: connect)
                service.finishWake(session: entry.session, on: target, error: nil)
            } catch {
                let reason = String(describing: error).split(whereSeparator: \.isNewline).joined(separator: " ").prefix(200)
                service.finishWake(session: entry.session, on: target, error: "respawn refused: \(reason)")
            }
            Self.beatClaudeWatch(store)
        }
    }

    /// Writes the watcher's heartbeat (`watch.alive`, seconds since 1970). Written after every
    /// step of a scan, not only at its end: a scan that moves or wakes many sessions lasts
    /// minutes, and a heartbeat older than its limit makes each new pane restart the watcher
    /// (refresh-env.zsh; 14 Nov 2026: restarted four times in the middle of one wake).
    private static func beatClaudeWatch(_ store: ClaudeAccountStore) {
        try? Data("\(Int(Date().timeIntervalSince1970))\n".utf8).write(to: store.root.appendingPathComponent("watch.alive"), options: .atomic)
    }

    /// How long a session's transcript (and its subagents') must be silent before a drain, seconds.
    private static let drainQuiet: Double = 90
    /// Shortest time between two drains by this watcher, seconds: sessions leave one by one,
    /// so the target's reading catches up and the resumes do not all reload at once.
    private static let drainSpacing: Double = 30
    /// When this watcher process last drained a session (one watcher: its only writer).
    private nonisolated(unsafe) static var lastDrainAt: Double = 0

    /// Moves at most one resting session off an account that is about to run out, so no
    /// turn fails (the mover above only acts after a failure). Keeps the readings of the
    /// accounts fresh first: one small probe per usable account per 10 minutes.
    /// Off while `<root>/drain.off` exists.
    private func drainClaudeSessions(store: ClaudeAccountStore, service: ClaudeAccountService, connect: () throws -> SocketClient) {
        guard !FileManager.default.fileExists(atPath: store.root.appendingPathComponent("drain.off").path) else { return }
        let records = Self.liveClaudeSessionRecords()
        guard !records.isEmpty else { return }
        if service.hasStaleAccounts() { service.refreshStaleAccounts() }
        let now = Date().timeIntervalSince1970
        guard now - Self.lastDrainAt >= Self.drainSpacing else { return }
        for record in records {
            guard let transcript = record.transcriptPath, Self.quietSeconds(transcript: transcript, session: record.sessionId, now: now) >= Self.drainQuiet else { continue }
            let lines = ClaudeUsageReader.tailLines(ofFileAt: transcript)
            // Only a session at rest: its turn is over, and its end is not a failure (those
            // belong to the mover).
            guard ClaudeUsageReader.turnEnded(transcriptLines: lines), ClaudeUsageReader.lastFailure(transcriptLines: lines) == nil else { continue }
            // Install A, item 5: a restart would end its background shells, monitors and crons
            // (15 Nov 2026, 00:59). The account's own limit still moves it, by the mover.
            let captured = Self.claudeSessionProcess(record)?.environment
            let family = ClaudeUsageReader.lastModelFamily(transcriptLines: lines)
            if let blocker = Self.claudeDrainBlocker(record) {
                // Logged once per session and watcher, and only when a drain was due.
                if service.drainWouldMove(session: record.sessionId, environment: captured, model: family),
                   Self.drainSkipsLogged.insert(record.sessionId).inserted {
                    store.log([ClaudeAccountEvent("drain-skip", [("session", record.sessionId), ("reason", blocker)])])
                }
                continue
            }
            guard let (from, target) = service.drainIfDue(session: record.sessionId, environment: captured, model: family) else { continue }
            Self.lastDrainAt = now
            respawnDrained(record, from: from, to: target, store: store, service: service, connect: connect)
            return
        }
    }

    /// Respawns a resting session's pane on `target` with the drain message, after the same
    /// guards as a move: a plain resume exists, the process is still this session's, and no
    /// turn started while the decision was made. Logs `drained` or `drain-failed`.
    private func respawnDrained(_ record: ClaudeHookSessionRecord, from: ClaudeAccount, to target: ClaudeAccount, store: ClaudeAccountStore, service: ClaudeAccountService, connect: () throws -> SocketClient) {
        guard let transcript = record.transcriptPath else { return }
        let captured = Self.claudeSessionProcess(record)?.environment
        let resume = ClaudeAccountMoveCommand.resumeCommand(
            sessionID: record.sessionId,
            executablePath: record.launchCommand?.executablePath,
            launchArguments: record.launchCommand?.arguments ?? [],
            launcher: record.launchCommand?.launcher,
            permissionMode: record.lastPermissionMode,
            workingDirectory: record.cwd ?? record.launchCommand?.workingDirectory,
            environment: captured ?? [:],
            pathFirst: Self.claudeAccountAppBin(environment: ProcessInfo.processInfo.environment),
            message: ClaudeAccountService.drainedMessage,
            // Install A, item 4: the model the session runs on now, not its launch model.
            model: ClaudeTranscriptEvidence.lastReply(transcriptLines: ClaudeUsageReader.tailLines(ofFileAt: transcript))?.model
        )
        guard let resume, Self.claudeSessionProcess(record) != nil else {
            service.drainFailed(session: record.sessionId, reason: "no plain claude resume, or the process ended")
            return
        }
        guard ClaudeUsageReader.turnEnded(transcriptLines: ClaudeUsageReader.tailLines(ofFileAt: transcript)) else {
            service.drainFailed(session: record.sessionId, reason: "a turn started")
            return
        }
        do {
            try respawnClaudePane(workspaceId: record.workspaceId, surfaceId: record.surfaceId, resume: resume, on: target, connect: connect)
            store.log([ClaudeAccountEvent("drained", [("session", record.sessionId), ("from", from.id), ("to", target.id)])])
        } catch {
            let reason = String(describing: error).split(whereSeparator: \.isNewline).joined(separator: " ").prefix(200)
            service.drainFailed(session: record.sessionId, reason: "respawn refused: \(reason)")
        }
    }

    /// `cmux claude-account drain --session <id> --to <account>`: moves one resting session
    /// to a chosen account now, by the same path as the watcher's drain (for a person's own
    /// choice, and for the live check of that path). Refuses a session in a turn, an account
    /// outside the pool, and an account that cannot take a session.
    func runClaudeAccountDrain(commandArgs: [String], store: ClaudeAccountStore) {
        let say = { (text: String) in print("cmux claude-account drain: \(text)") }
        guard let socketPath = ProcessInfo.processInfo.environment["CMUX_SOCKET_PATH"], !socketPath.isEmpty else { return say("CMUX_SOCKET_PATH is not set") }
        guard let session = optionValue(commandArgs, name: "--session"), let wanted = optionValue(commandArgs, name: "--to") else { return say("usage: --session <id> --to <account>") }
        let pool = store.pool()
        let service = claudeAccountService(store: store)
        guard let record = Self.liveClaudeSessionRecords().first(where: { $0.sessionId == session }), let transcript = record.transcriptPath else { return say("no live session with that id") }
        guard let target = pool.first(where: { $0.id == wanted }) else { return say("account \(wanted) is not in the pool") }
        guard let from = Self.claudeSessionProcess(record)?.environment.flatMap({ store.account(in: $0, pool: pool) }) else { return say("the session's own account is unknown") }
        guard from.id != target.id else { return say("the session already runs on account \(wanted)") }
        let lines = ClaudeUsageReader.tailLines(ofFileAt: transcript)
        guard ClaudeUsageReader.turnEnded(transcriptLines: lines) else { return say("the session is in a turn; try again when it rests") }
        guard service.drainByHand(session: session, from: from, to: target, model: ClaudeUsageReader.lastModelFamily(transcriptLines: lines)) else { return say("account \(wanted) cannot take a session now") }
        respawnDrained(record, from: from, to: target, store: store, service: service) {
            try self.connectClient(socketPath: socketPath, explicitPassword: nil, launchIfNeeded: false)
        }
        say("asked; see switch.log")
    }

    /// Seconds since the session's transcript, or any of its subagents' transcripts, was last
    /// written: a main thread at rest with a subagent still working is not at rest.
    private static func quietSeconds(transcript: String, session: String, now: Double) -> Double {
        let manager = FileManager.default
        var newest = ((try? manager.attributesOfItem(atPath: transcript))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? now
        let subagents = ((transcript as NSString).deletingLastPathComponent as NSString).appendingPathComponent("\(session)/subagents")
        for name in (try? manager.contentsOfDirectory(atPath: subagents)) ?? [] {
            let path = (subagents as NSString).appendingPathComponent(name)
            if let date = (try? manager.attributesOfItem(atPath: path))?[.modificationDate] as? Date { newest = max(newest, date.timeIntervalSince1970) }
        }
        return now - newest
    }

    /// Registers in the hook store every Claude process that runs in a Vmux pane without
    /// Vmux's hooks (launched by an absolute path, or with no `--settings`), so the rotation
    /// moves, parks and wakes it like any session (6 Dec 2026, 14:31Z: LEAD-2 sat at its weekly
    /// limit, unseen). Its record is built from the process itself: command line, working
    /// folder, pane variables, account variables, and its transcript found by session id.
    /// Logs `adopt` once per session (the record makes it tracked). O(processes + projects).
    static func adoptUnhookedClaudeSessions(store: ClaudeAccountStore) {
        let now = Date().timeIntervalSince1970
        if now - claudeProcessTable.at > 5 { claudeProcessTable = (now, ClaudeAccountProcessIdentity.liveClaudeProcesses()) }
        let hooks = ClaudeHookSessionStore()
        let tracked = Set(((try? hooks.withLockedState(persist: false) { Array($0.sessions.keys) }) ?? []).map { $0.lowercased() })
        let environment = ProcessInfo.processInfo.environment
        for (session, process) in ClaudeAccountAdoption.unmanaged(claudeProcessTable.table, tracked: tracked) {
            let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
            let config = process.environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.claude"
            guard let transcript = ClaudeAccountAdoption.transcript(session: session, configRoot: URL(fileURLWithPath: config)),
                  let surface = process.environment[ClaudeAccountProcessIdentity.surfaceVariable],
                  let workspace = process.environment[ClaudeAccountProcessIdentity.workspaceVariable] else { continue }
            let folder = ClaudeAccountProcessIdentity.workingDirectory(of: process.pid)
            let accountVariables = process.environment.filter { [ClaudeAccountStore.slotVariable, ClaudeAccountStore.chosenVariable, "CLAUDE_CONFIG_DIR"].contains($0.key) }
            let launch = AgentHookLaunchCommandRecord(
                executablePath: process.arguments.first, arguments: process.arguments, workingDirectory: folder,
                environment: accountVariables, capturedAt: now, source: "vmux-account-adopt"
            )
            do {
                _ = try hooks.upsert(sessionId: session, workspaceId: workspace, surfaceId: surface, cwd: folder, transcriptPath: transcript, pid: Int(process.pid), launchCommand: launch)
                store.log([ClaudeAccountEvent("adopt", [("session", session), ("surface", surface), ("pid", String(process.pid)), ("reason", "no Vmux hooks")])])
            } catch {
                store.log([ClaudeAccountEvent("adopt-failed", [("session", session), ("reason", String(describing: error).prefix(120).description)])])
            }
        }
    }

    /// The hook store's Claude sessions whose process still runs (pid and start time), with a
    /// transcript and a pane: every workspace, not a fixed list.
    static func liveClaudeSessionRecords() -> [ClaudeHookSessionRecord] {
        let sessions = (try? ClaudeHookSessionStore().withLockedState(persist: false) { Array($0.sessions.values) }) ?? []
        return sessions.filter { $0.transcriptPath != nil && !$0.surfaceId.isEmpty && !$0.workspaceId.isEmpty && claudeSessionProcess($0) != nil }
            .sorted { $0.sessionId < $1.sessionId }
    }

    /// The running process of a session and the variables that name its account.
    struct ClaudeSessionProcess {
        let pid: Int32
        /// The account variables; nil when the account is not known.
        let environment: [String: String]?
        /// True when the hook record named another process (or none) and the process table
        /// was used instead.
        let fromProcessTable: Bool
    }

    /// The process table's Claude processes by resumed session id, read at most every 5 s
    /// (one writer: the watcher's or the command's only thread).
    private nonisolated(unsafe) static var claudeProcessTable: (at: Double, table: [String: ClaudeLiveProcess]) = (0, [:])

    /// The process table's Claude that resumes `session` in the pane `surfaceID`, or nil.
    static func claudeProcess(session: String, surfaceID: String) -> ClaudeLiveProcess? {
        let now = Date().timeIntervalSince1970
        if now - claudeProcessTable.at > 5 { claudeProcessTable = (now, ClaudeAccountProcessIdentity.liveClaudeProcesses()) }
        guard let live = claudeProcessTable.table[session.lowercased()], live.isIn(surfaceID: surfaceID) else { return nil }
        return live
    }

    /// The process that runs a session now. The process table decides when it shows a Claude
    /// that resumes this session in this record's pane: its pid and its own account variables
    /// (14 Nov 2026: a hook record kept the old pid and the old account after a move, or lost
    /// its pid). Else the record's own process if it still runs (a first launch has no
    /// `--resume`). Nil when the session runs nowhere, or only in some other pane.
    static func claudeSessionProcess(_ record: ClaudeHookSessionRecord) -> ClaudeSessionProcess? {
        if let live = claudeProcess(session: record.sessionId, surfaceID: record.surfaceId) {
            let recorded = record.pid.map { Int32($0) } == live.pid
            return ClaudeSessionProcess(pid: live.pid, environment: live.environment, fromProcessTable: !recorded)
        }
        guard isLive(record), let pid = record.pid else { return nil }
        return ClaudeSessionProcess(pid: Int32(pid), environment: record.launchCommand.map { $0.environment ?? [:] }, fromProcessTable: false)
    }

    /// Whether a hook record's process still runs (same pid, same start time).
    private static func isLive(_ record: ClaudeHookSessionRecord) -> Bool {
        ClaudeAccountProcessIdentity.failedProcessPID(
            recordPID: record.pid.map { Int32($0) }, recordStartSeconds: record.pidStartSeconds,
            eventPID: nil, startSeconds: ClaudeAccountProcessIdentity.startSeconds(of:)
        ) != nil
    }

    /// `ok`, `denied` or `down`: what a ping on a new connection gives.
    private static func claudeAccountSocketState(_ connect: () throws -> SocketClient) -> String {
        guard let client = try? connect() else { return "down" }
        defer { client.close() }
        guard let reply = try? client.send(command: "ping") else { return "down" }
        return reply.contains("PONG") ? "ok" : (reply.lowercased().contains("denied") ? "denied" : "down")
    }

    /// Starts the mover detached (own session, so the pane's teardown cannot stop it) after a
    /// `StopFailure` that may be a usage limit or a dead login. Fast: it only spawns.
    func startClaudeAccountMoveIfNeeded(_ failure: ClaudeStopFailure, sessionId: String?, transcriptPath: String?, workspaceId: String, surfaceId: String) {
        // `.apiError` too: `oauth_org_not_allowed` (a dead login) is classified there. The
        // mover reads the transcript record and ignores anything else (amendment A).
        guard [.usageLimit, .rateLimited, .authentication, .apiError].contains(failure.reason),
              let sessionId, let transcriptPath, !ClaudeAccountStore.standard().pool().isEmpty else { return }
        Self.spawnDetached(["claude-account", "move", "--session", sessionId, "--transcript", transcriptPath, "--workspace", workspaceId, "--surface", surfaceId])
    }

    /// Starts this CLI with `words` in its own session (the pane's teardown cannot stop it),
    /// stdio on /dev/null, inheriting this environment. Returns at once.
    static func spawnDetached(_ words: [String]) {
        let env = ProcessInfo.processInfo.environment
        let executable = [env["CMUX_CLAUDE_HOOK_CMUX_BIN"], env["CMUX_BUNDLED_CLI_PATH"], Bundle.main.executablePath]
            .compactMap { $0 }.first { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }
        guard let executable else { return }
        let arguments = [executable] + words
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for descriptor: Int32 in [0, 1, 2] {
            posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", descriptor == 0 ? O_RDONLY : O_WRONLY, 0)
        }
        let argv = arguments.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        _ = posix_spawn(&pid, executable, &actions, &attributes, argv, environ)
    }

    /// Every descendant of a process, from the kernel's child lists.
    private static func descendantPIDs(of root: Int32) -> [Int32] {
        var found: [Int32] = []
        var queue = [root]
        while let pid = queue.popLast(), found.count < 256 {
            var children = [pid_t](repeating: 0, count: 256)
            let bytes = proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<pid_t>.size))
            let count = max(0, Int(bytes))
            let list = Array(children.prefix(min(count, children.count))).filter { $0 > 0 }
            found += list
            queue += list
        }
        return found
    }
}

// MARK: - Vmux install A (16 Nov 2026)
//
// - `cmux team start --plan <file>`, `stop`, `status`, `label` (item 1, item 6);
// - the watcher's state steps: teams refreshed, parked sessions that ran dropped (item 7),
//   Fable marks ended by live Fable replies (item 8);
// - the switch in place of a team seat at a Fable limit (item 3(b)), with one line to the lead;
// - the drain's background-work check (item 5) and `drain-check`;
// - the submit check of `cmux paste --submit` and `cmux send` (item 9).
// Only item 3(b) and the lead's line type into panes, and only for started teams.

/// What a switch in place needs, passed to a detached `claude-account model-switch`.
struct ClaudeModelSwitchJob {
    let recordID: String
    let session: String
    let transcript: String
    let workspaceId: String
    let surfaceId: String
    let model: String
    /// The account id the session stays on.
    let account: String

    /// The verb's options, in the order ``init?(arguments:)`` reads them.
    var arguments: [String] {
        ["--record", recordID, "--session", session, "--transcript", transcript, "--workspace", workspaceId,
         "--surface", surfaceId, "--model", model, "--account", account]
    }

    /// Creates a job from explicit values.
    init(recordID: String, session: String, transcript: String, workspaceId: String, surfaceId: String, model: String, account: String) {
        self.recordID = recordID
        self.session = session
        self.transcript = transcript
        self.workspaceId = workspaceId
        self.surfaceId = surfaceId
        self.model = model
        self.account = account
    }

    /// Reads a job from the verb's options; nil when one is missing.
    init?(arguments args: [String], value: ([String], String) -> String?) {
        guard let record = value(args, "--record"), let session = value(args, "--session"), let transcript = value(args, "--transcript"),
              let workspace = value(args, "--workspace"), let surface = value(args, "--surface"), let model = value(args, "--model"),
              let account = value(args, "--account") else { return nil }
        self.init(recordID: record, session: session, transcript: transcript, workspaceId: workspace, surfaceId: surface, model: model, account: account)
    }
}

extension CMUXCLI {
    /// The model team seats switch to on a Fable limit (item 3(b)).
    static let teamOpusModel = ClaudeAccountPicker.opusModel

    /// Claude's own default model for a launch with no `--model`: `ANTHROPIC_MODEL`, else the
    /// `model` of the settings file in `CLAUDE_CONFIG_DIR` (or `~/.claude`). Nil when unknown.
    static func claudeDefaultModel(environment: [String: String]) -> String? {
        if let model = environment["ANTHROPIC_MODEL"], !model.isEmpty { return model }
        let dir = environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? (NSHomeDirectory() + "/.claude")
        guard let data = FileManager.default.contents(atPath: dir + "/settings.json"),
              let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return settings["model"] as? String
    }
    /// Sessions whose skipped drain was already logged by this watcher process.
    private nonisolated(unsafe) static var drainSkipsLogged: Set<String> = []

    /// The model a session switches to in place on a model-only limit: Opus for the lead and
    /// the seats of a started team with item 3(b) on; nil anywhere else (today's behaviour).
    static func teamInPlaceModel(workspaceId: String, stableSurfaceId: String?) -> String? {
        guard let (team, _) = VmuxTeamStore.standard().role(workspaceID: workspaceId, stableSurfaceID: stableSurfaceId),
              team.switchesToOpusOnFableLimit else { return nil }
        return teamOpusModel
    }

    /// The resume command of a session from its hook record (POSIX, no account selection).
    func claudeResumeCommand(session: String, record: ClaudeHookSessionRecord?, message: String, model: String?) -> String? {
        let env = ProcessInfo.processInfo.environment
        // The captured launch variables, then the event's (newer) ones.
        let launchEnvironment = (record?.launchCommand?.environment ?? [:]).merging(env) { _, event in event }
        return ClaudeAccountMoveCommand.resumeCommand(
            sessionID: session,
            executablePath: record?.launchCommand?.executablePath,
            launchArguments: record?.launchCommand?.arguments ?? [],
            launcher: record?.launchCommand?.launcher,
            permissionMode: record?.lastPermissionMode,
            workingDirectory: record?.cwd ?? record?.launchCommand?.workingDirectory,
            environment: launchEnvironment,
            pathFirst: Self.claudeAccountAppBin(environment: env),
            message: message,
            model: model
        )
    }

    /// Why the precautionary move must leave a session where it is (item 5), from its hook
    /// record: the last Stop's lists, else the two flags stored before install A.
    static func claudeDrainBlocker(_ record: ClaudeHookSessionRecord) -> String? {
        ClaudeBackgroundWork.drainBlocker(
            tasks: record.backgroundTasksAtStop, crons: record.sessionCronsAtStop,
            hadPendingWork: record.hadPendingBackgroundWorkAtStop, hadCrons: record.hadSessionCronsAtStop
        )
    }

    /// `cmux claude-account drain-check [--session <id>]`: prints, for each live session (or
    /// one), whether the precautionary move would skip it and why. Reads only.
    func runClaudeAccountDrainCheck(commandArgs: [String]) {
        let wanted = optionValue(commandArgs, name: "--session")
        for record in Self.liveClaudeSessionRecords() where wanted == nil || record.sessionId == wanted {
            let tasks = record.backgroundTasksAtStop.map { "\($0.count) stored" } ?? "none stored"
            let verdict = Self.claudeDrainBlocker(record).map { "skip (\($0))" } ?? "may move"
            print("\(record.sessionId) \(verdict); tasks: \(tasks), crons: \(record.sessionCronsAtStop.map { "\($0.count) stored" } ?? "none stored")")
        }
    }

    // MARK: Watcher state steps

    /// Records where each started team's lead is now: its live hook record, else any process
    /// of its pane (the shell carries the pane's variables before Claude starts).
    static func refreshVmuxTeams(_ records: [ClaudeHookSessionRecord]) {
        let teams = VmuxTeamStore.standard()
        for team in teams.teams() {
            let lead = team.leadStableSurfaceID
            if let record = records.filter({ $0.stableSurfaceId?.caseInsensitiveCompare(lead) == .orderedSame }).max(by: { $0.updatedAt < $1.updatedAt }) {
                teams.refresh(leadStableSurfaceID: lead, workspaceID: record.workspaceId, leadSurfaceID: record.surfaceId)
                continue
            }
            let keys: Set<String> = ["CMUX_WORKSPACE_ID", "CMUX_SURFACE_ID"]
            if let found = ClaudeAccountProcessIdentity.processes(where: "CMUX_STABLE_SURFACE_ID", equals: lead, keeping: keys).first,
               let workspace = found.environment["CMUX_WORKSPACE_ID"], let surface = found.environment["CMUX_SURFACE_ID"] {
                teams.refresh(leadStableSurfaceID: lead, workspaceID: workspace, leadSurfaceID: surface)
            }
        }
    }

    /// Item 7: a parked session that runs a turn again (resumed by hand, or on Opus) leaves
    /// the parked list, with its decision closed, before any wake can restart it.
    static func dropParkedSessionsThatRan(_ records: [ClaudeHookSessionRecord], store: ClaudeAccountStore, service: ClaudeAccountService) {
        let parked = store.peekState().parked
        guard !parked.isEmpty else { return }
        let pool = store.pool()
        var ran: [(session: String, account: ClaudeAccount?)] = []
        for entry in parked {
            guard let record = records.first(where: { $0.sessionId == entry.session }), let transcript = record.transcriptPath,
                  ClaudeTranscriptEvidence.ranTurn(after: entry.at, transcriptLines: ClaudeUsageReader.tailLines(ofFileAt: transcript)) else { continue }
            let account = claudeSessionProcess(record)?.environment.flatMap { store.account(in: $0, pool: pool) }
            ran.append((session: entry.session, account: account))
        }
        service.dropParkedSessions(ran)
    }

    /// Item 8: hands each live session's last reply, with its account and process start, to
    /// the service, which ends the model marks those replies prove wrong. Skipped when no
    /// model mark is active.
    static func observeLiveClaudeReplies(_ records: [ClaudeHookSessionRecord], store: ClaudeAccountStore, service: ClaudeAccountService) {
        let now = Date().timeIntervalSince1970
        guard store.peekState().slots.values.contains(where: { ($0.modelOutUntil ?? [:]).values.contains { now < $0 } }) else { return }
        let pool = store.pool()
        var replies: [ClaudeAccountService.LiveReply] = []
        for record in records {
            guard let transcript = record.transcriptPath, let process = claudeSessionProcess(record),
                  let account = process.environment.flatMap({ store.account(in: $0, pool: pool) }),
                  let started = ClaudeAccountProcessIdentity.startSeconds(of: process.pid),
                  case let lines = ClaudeUsageReader.tailLines(ofFileAt: transcript, maxBytes: 262_144),
                  let reply = ClaudeTranscriptEvidence.lastReply(transcriptLines: lines) else { continue }
            // A session whose transcript now ends on a failure proves nothing (fix round 1, P2-4).
            replies.append(.init(account: account, reply: reply, processStart: Double(started), endsOnFailure: ClaudeUsageReader.lastFailure(transcriptLines: lines) != nil))
        }
        service.observeLiveReplies(replies)
    }

    // MARK: Switch in place (item 3(b))

    /// `cmux claude-account model-switch --record ... --model <id> --account <id>`: the
    /// detached worker the watcher starts for one switch in place. Needs `CMUX_SOCKET_PATH`.
    func runClaudeAccountModelSwitch(commandArgs: [String], store: ClaudeAccountStore) {
        guard let job = ClaudeModelSwitchJob(arguments: commandArgs, value: { self.optionValue($0, name: $1) }) else {
            print("usage: cmux claude-account model-switch --record <id> --session <id> --transcript <path> --workspace <id> --surface <id> --model <id> --account <id>")
            return
        }
        guard let socketPath = optionValue(commandArgs, name: "--socket") ?? ProcessInfo.processInfo.environment["CMUX_SOCKET_PATH"], !socketPath.isEmpty else {
            ClaudeAccountService(store: store, prober: ClaudeAccountProbe(executable: "/usr/bin/false")).finishModelSwitch(recordID: job.recordID, error: "no socket")
            return
        }
        runClaudeModelSwitch(job) { try self.connectClient(socketPath: socketPath, explicitPassword: nil, launchIfNeeded: false) }
    }

    /// Switches one team seat at a Fable limit to `job.model`, keeping its account and its
    /// process (so its background jobs live on):
    /// 1. the prompt must read `empty` (never `--force`): a draft, a dialog or an unreadable
    ///    prompt types nothing, and the switch is tried again in 5 min (4 times at most);
    /// 2. `/model <id>`, confirmed by "Set model to" naming that model in the transcript;
    /// 3. a continue prompt (`/model` starts no turn), confirmed in the transcript;
    /// 4. if 2 or 3 fails, a resume with `--model <id>` on the same account instead;
    /// 5. the decision is marked done, so neither tool copy acts on that record again;
    /// 6. the first reply is awaited (4 min): on another model, the resume of step 4 is used;
    /// 7. one line to the lead, with any change of `~/.claude/settings.json`'s `model` key
    ///    (Claude saves `/model` as the default for new sessions); that file is never written.
    func runClaudeModelSwitch(_ job: ClaudeModelSwitchJob, connect: () throws -> SocketClient) {
        let store = ClaudeAccountStore.standard()
        let service = claudeAccountService(store: store)
        let started = Date().timeIntervalSince1970
        let family = ClaudeTranscriptEvidence.family(of: job.model) ?? job.model
        let defaultBefore = Self.claudeDefaultModelSetting()
        let seat = "\(job.surfaceId.prefix(8)) (session \(job.session.prefix(8)))"
        let attempt = store.peekState().decisions[job.recordID]?.attempts ?? 1
        let target = ["workspace_id": job.workspaceId, "surface_id": job.surfaceId]
        // Only the pane that still runs this session's process is typed into (as for a move).
        let current = try? ClaudeHookSessionStore().lookup(sessionId: job.session)
        guard let current, current.surfaceId.caseInsensitiveCompare(job.surfaceId) == .orderedSame, Self.claudeSessionProcess(current) != nil else {
            service.finishModelSwitch(recordID: job.recordID, error: "pane no longer runs the session")
            return
        }
        // 1. Nothing is typed unless the prompt is empty.
        let box = (try? connect()).flatMap { client -> String? in
            defer { client.close() }
            return Self.claudeInputState(target: target, client: client)
        } ?? "unreadable"
        guard box == "empty" else {
            service.finishModelSwitch(recordID: job.recordID, error: "prompt \(box), nothing typed")
            if attempt == 1 || attempt >= service.engine.maximumAttempts {
                let last = attempt >= service.engine.maximumAttempts ? " Last try: switch it by hand." : " Tried again in 5 min."
                noteTeamLead(workspaceId: job.workspaceId, text: "seat \(seat) hit the Fable limit on account \(job.account). Not switched to Opus: its prompt shows a \(box).\(last)", connect: connect)
            }
            return
        }
        // 2 and 3. `/model`, then the continue prompt.
        var how = "in place"
        var problem: String?
        do {
            try Self.typeModelCommand(job.model, target: target, connect: connect)
            // Claude Code may answer `/model` with its own "Switch model?" dialog (seen live on
            // 16 Nov 2026, 16:25, scratch seat B); the switch is what was asked, so its "Yes"
            // choice is taken, once, and only when it is the highlighted one for this model.
            var confirmedDialog = false
            guard Self.waitUntil(seconds: 20, {
                if !confirmedDialog, Self.confirmModelSwitchDialog(model: job.model, target: target, connect: connect) {
                    confirmedDialog = true
                    store.log([ClaudeAccountEvent("model-switch-dialog", [("session", job.session), ("answer", "yes")])])
                }
                return ClaudeTranscriptEvidence.modelSwitchConfirmed(to: family, after: started, transcriptLines: ClaudeUsageReader.tailLines(ofFileAt: job.transcript, maxBytes: 262_144))
            }) else {
                throw CLIError(message: "no \"Set model to\" for \(job.model) in the transcript")
            }
            let client = try connect()
            defer { client.close() }
            _ = try deliverVerifiedSubmit(text: ClaudeAccountService.modelSwitchMessage(model: job.model), target: target, transcript: job.transcript, client: client)
        } catch {
            problem = Self.oneLine(error)
        }
        // 4. The resume fallback, only when the seat is visibly stuck (fix round 1, P2-5: a
        // late proof is not a failure, and a resume ends the background jobs 3(b) protects).
        if let reason = problem {
            switch Self.seatAfterUnconfirmedSwitch(job, started: started, target: target, connect: connect) {
            case .working:
                // It replied or runs a turn: no restart. The first reply below tells the model.
                store.log([ClaudeAccountEvent("model-switch-unconfirmed", [("session", job.session), ("reason", reason), ("seat", "working, no resume")])])
                problem = nil
                how = "unconfirmed (\(reason)), but the seat is working"
            case .unclear:
                // Nothing to see either way: no restart now, tried again later (bounded).
                service.finishModelSwitch(recordID: job.recordID, error: "\(reason); seat neither stuck nor working")
                store.log([ClaudeAccountEvent("model-switch-unconfirmed", [("session", job.session), ("reason", reason), ("seat", "unclear, tried again in 5 min")])])
                return
            case .stuck:
                break
            }
        }
        if let reason = problem {
            store.log([ClaudeAccountEvent("model-switch-fallback", [("session", job.session), ("reason", reason)])])
            if let error = resumeOnModel(job, connect: connect) {
                service.finishModelSwitch(recordID: job.recordID, error: "\(reason); resume refused: \(error)")
                noteTeamLead(workspaceId: job.workspaceId, text: "seat \(seat) hit the Fable limit on account \(job.account). The switch to Opus failed (\(reason)); the resume was refused too. Tried again in 5 min.", connect: connect)
                return
            }
            how = "by a resume (\(reason))"
        }
        // 5. Done: no tool copy acts on this limit record again.
        service.finishModelSwitch(recordID: job.recordID, error: nil)
        // 6. The first reply.
        var reply: ClaudeReply?
        _ = Self.waitUntil(seconds: 240) {
            reply = ClaudeTranscriptEvidence.firstReply(after: started, transcriptLines: ClaudeUsageReader.tailLines(ofFileAt: job.transcript, maxBytes: 262_144))
            return reply != nil
        }
        var check = reply.map { "first reply on \($0.model)" } ?? "no reply yet after 4 min"
        if let reply, reply.family != family, problem == nil {
            store.log([ClaudeAccountEvent("model-switch-fallback", [("session", job.session), ("reason", "first reply on \(reply.model)")])])
            check = resumeOnModel(job, connect: connect).map { "first reply on \(reply.model), and the resume was refused: \($0)" }
                ?? "first reply on \(reply.model), so it was resumed with --model \(job.model)"
        }
        store.log([ClaudeAccountEvent("model-switched", [("session", job.session), ("slot", job.account), ("model", job.model), ("how", how), ("check", check)])])
        // 7. The lead's line, with the default model for new sessions if it changed.
        let defaultAfter = Self.claudeDefaultModelSetting()
        var line = "seat \(seat) hit the Fable limit on account \(job.account), which still has credit: switched to \(job.model) \(how); \(check)."
        if defaultAfter != defaultBefore {
            store.log([ClaudeAccountEvent("default-model-changed", [("was", defaultBefore ?? "none"), ("now", defaultAfter ?? "none"), ("by", "/model in session \(job.session)")])])
            line += " The default model for new sessions is now \(defaultAfter ?? "unset"), was \(defaultBefore ?? "unset")."
        }
        noteTeamLead(workspaceId: job.workspaceId, text: line, connect: connect)
    }

    /// How a seat looks after a switch that was not confirmed (fix round 1, P2-5).
    enum SeatAfterSwitch {
        /// A reply or a prompt after the switch began, or its hooks say a turn runs.
        case working
        /// Its prompt still holds text, or its screen shows the limit: the resume is needed.
        case stuck
        /// Neither.
        case unclear
    }

    /// Looks once more at a seat whose `/model` or continue prompt was not proven in time,
    /// before any resume: its transcript, its hook record, its prompt and its screen.
    static func seatAfterUnconfirmedSwitch(_ job: ClaudeModelSwitchJob, started: Double, target: [String: String], connect: () throws -> SocketClient) -> SeatAfterSwitch {
        let lines = ClaudeUsageReader.tailLines(ofFileAt: job.transcript, maxBytes: 262_144)
        if ClaudeTranscriptEvidence.ranTurn(after: started, transcriptLines: lines) { return .working }
        if let record = try? ClaudeHookSessionStore().lookup(sessionId: job.session), record.agentLifecycle == .running, record.updatedAt > started { return .working }
        guard let client = try? connect() else { return .unclear }
        defer { client.close() }
        if claudeInputBox(target: target, client: client).state == "draft" { return .stuck }
        let screen = (try? client.sendV2(method: "surface.read_text", params: target))?["text"] as? String ?? ""
        let bottom = screen.split(separator: "\n").suffix(15).joined(separator: "\n").lowercased()
        if bottom.contains("limit"), bottom.contains("hit your") || bottom.contains("reached your") { return .stuck }
        return .unclear
    }

    /// Restarts the session on its own account with `--model <job.model>` and the continue
    /// prompt. Returns nil when done, else the reason.
    private func resumeOnModel(_ job: ClaudeModelSwitchJob, connect: () throws -> SocketClient) -> String? {
        let store = ClaudeAccountStore.standard()
        guard let account = store.pool().first(where: { $0.id == job.account }) else { return "account \(job.account) not in the pool" }
        let record = try? ClaudeHookSessionStore().lookup(sessionId: job.session)
        guard let resume = claudeResumeCommand(session: job.session, record: record, message: ClaudeAccountService.modelSwitchMessage(model: job.model), model: job.model) else {
            return "no plain claude resume for this launch"
        }
        do {
            try respawnClaudePane(workspaceId: job.workspaceId, surfaceId: job.surfaceId, resume: resume, on: account, connect: connect)
            return nil
        } catch {
            return String(Self.oneLine(error).prefix(200))
        }
    }

    /// Types `/model <id>` and presses Enter in a pane, as a person would.
    private static func typeModelCommand(_ model: String, target: [String: String], connect: () throws -> SocketClient) throws {
        let client = try connect()
        defer { client.close() }
        _ = try client.sendV2(method: "surface.send_text", params: target.merging(["text": "/model \(model)"]) { _, new in new })
        // The slash-command menu settles before the key, as after a person's typing.
        Thread.sleep(forTimeInterval: 0.4)
        _ = try client.sendV2(method: "surface.send_key", params: target.merging(["key": "enter"]) { _, new in new })
    }

    /// Presses Enter on Claude Code's "Switch model?" dialog when it is open in the pane and its
    /// highlighted choice is "Yes, switch to <the model's name>" (`claude-opus-5-5` reads
    /// "Opus 5.5"). Returns whether it pressed. Any other dialog or screen is left alone.
    /// The screen decides, not `surface.input_state`: that dialog reads `unknown` there
    /// (measured 16 Nov 2026, 17:00, scratch seat C). Both lines must be in the screen's last
    /// 12 lines, where the live dialog is drawn, so a quote of it in the history never counts.
    static func confirmModelSwitchDialog(model: String, target: [String: String], connect: () throws -> SocketClient) -> Bool {
        guard let client = try? connect() else { return false }
        defer { client.close() }
        guard let screen = (try? client.sendV2(method: "surface.read_text", params: target))?["text"] as? String else { return false }
        let bottom = screen.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(12)
        guard bottom.contains(where: { $0.contains("Switch model?") }) else { return false }
        // "claude-opus-5-5" names itself "Opus 5.5" in Claude Code.
        let parts = model.split(separator: "-").dropFirst()
        guard let name = parts.first.map({ $0.prefix(1).uppercased() + $0.dropFirst() }) else { return false }
        let version = parts.dropFirst().joined(separator: ".")
        let wanted = "Yes, switch to \(name) \(version)"
        let highlighted = bottom.contains { $0.contains("❯") && $0.contains(wanted) }
        guard highlighted else { return false }
        return (try? client.sendV2(method: "surface.send_key", params: target.merging(["key": "enter"]) { _, new in new })) != nil
    }

    /// The `model` key of `~/.claude/settings.json` (Claude's default for new sessions), or
    /// nil when absent or unreadable. Read only, never written by Vmux.
    static func claudeDefaultModelSetting() -> String? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
        guard let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["model"] as? String
    }

    /// Runs `check` twice a second until it is true or `seconds` passed; returns the last result.
    @discardableResult
    static func waitUntil(seconds: Double, _ check: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if check() { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return check()
    }

    /// An error as one line.
    static func oneLine(_ error: Error) -> String {
        ((error as? CLIError)?.message ?? String(describing: error)).split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    // MARK: Lead line

    /// Sends one line to the lead of the started team of `workspaceId`, through the verified
    /// submit. A prompt that holds a draft or a dialog is tried again every 10 s for a minute;
    /// then the line is only logged (`team-note-undelivered`). Never typed with `--force`.
    func noteTeamLead(workspaceId: String, text: String, connect: () throws -> SocketClient) {
        let store = ClaudeAccountStore.standard()
        guard let team = VmuxTeamStore.standard().team(workspaceID: workspaceId) else { return }
        let target = ["workspace_id": team.workspaceID, "surface_id": team.leadSurfaceID]
        // Only into a live Claude session: in a plain shell the line would run as a command.
        guard let transcript = Self.claudeTranscriptPath(surfaceId: team.leadSurfaceID) else {
            store.log([ClaudeAccountEvent("team-note-undelivered", [("team", team.name), ("reason", "no live Claude session in the lead pane"), ("text", String(text.prefix(160)))])])
            return
        }
        let message = "From Vmux: " + text
        var reason = "no attempt"
        for attempt in 0..<7 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 10) }
            guard let client = try? connect() else {
                reason = "socket down"
                continue
            }
            defer { client.close() }
            let box = Self.claudeInputState(target: target, client: client)
            guard box == "empty" else {
                reason = "lead prompt \(box ?? "unreadable")"
                continue
            }
            do {
                let result = try deliverVerifiedSubmit(text: message, target: target, transcript: transcript, client: client)
                store.log([ClaudeAccountEvent("team-note", [("team", team.name), ("result", result), ("text", String(text.prefix(160)))])])
                return
            } catch {
                reason = Self.oneLine(error)
                break
            }
        }
        store.log([ClaudeAccountEvent("team-note-undelivered", [("team", team.name), ("reason", reason), ("text", String(text.prefix(160)))])])
    }

    // MARK: Verified submit (item 9)

    /// `surface.input_state`'s `state` for a target (`empty`, `draft`, `dialog`, `unknown`);
    /// nil when the app cannot answer.
    static func claudeInputState(target: [String: String], client: SocketClient) -> String? {
        (try? client.sendV2(method: "surface.input_state", params: target))?["state"] as? String
    }

    /// The transcript of the live Claude session in a pane, from the hook store; nil for a
    /// pane with none (not a Claude pane, or no hook record yet).
    static func claudeTranscriptPath(surfaceId: String) -> String? {
        liveClaudeSessionRecords().filter { $0.surfaceId.caseInsensitiveCompare(surfaceId) == .orderedSame }
            .max { $0.updatedAt < $1.updatedAt }?.transcriptPath
    }

    /// Pastes `text` into an agent pane and presses its submit key, then proves the submit with
    /// the transcript (``confirmSubmit``): the switch worker and the lead's line always wait for
    /// it, whatever the CLI default. Returns `sent`, `queued` or `unverified`.
    func deliverVerifiedSubmit(text: String, target: [String: String], transcript: String?, client: SocketClient) throws -> String {
        let since = Date().timeIntervalSince1970
        var params: [String: Any] = ["text": text, "submit_key": "return"]
        for (key, value) in target { params[key] = value }
        _ = try client.sendV2(method: "terminal.paste", params: params)
        return try confirmSubmit(text: text, since: since, target: target, transcript: transcript, client: client, prove: true) ?? "unverified"
    }

    /// How long the transcript proof is awaited, seconds. Claude writes its transcript in
    /// batches: a prompt's record reached the file 5.7 to 9.7 s after the send on 16 Nov 2026
    /// (scratch seat, idle and mid-turn alike).
    static let submitProofWait: Double = 20
    /// The extra submit key presses happen in this first part of the wait only, seconds.
    static let submitRetryWindow: Double = 3.5

    /// After a text was typed and its submit key pressed: the prompt reading `empty` is the
    /// fast check; the proof is the text in the target's transcript, as a prompt or as a
    /// queued prompt (``ClaudeTranscriptEvidence/submitEvidence``), awaited up to
    /// ``submitProofWait``. While the text still sits in the prompt, the submit key is pressed
    /// again, 3 times at most over about 3 s. Throws "typed but not sent" without proof, and a
    /// distinct error when a new prompt holds other text (a lost chunk). With no transcript
    /// (not a Claude pane) the prompt check alone decides and the result is `unverified`.
    /// Whether `paste --submit` and `send "...\n"` wait for the transcript proof by default:
    /// no (fix round 1, point 8, both leads 16 Nov 17:53). `--prove` asks for it; a session
    /// started less than ``submitYoungSession`` ago or with no prompt yet takes it too; the
    /// switch worker and the lead's line always take it.
    static let submitProvesByDefault = false
    /// A session younger than this takes the transcript proof by default, seconds.
    static let submitYoungSession: Double = 60

    /// What one read of a pane's input box gives: `empty`, `draft`, `dialog`, `unknown` (nil
    /// when the app cannot answer), the draft's length as drawn on screen, and whether the
    /// app knows an agent there.
    static func claudeInputBox(target: [String: String], client: SocketClient) -> (state: String?, length: Int?, agent: Bool) {
        let reply = try? client.sendV2(method: "surface.input_state", params: target)
        return (reply?["state"] as? String, (reply?["draft_length"] as? NSNumber)?.intValue, (reply?["agent"] as? Bool) == true)
    }

    /// After a text was typed and its submit key pressed (fix round 1, point 8). Returns what
    /// was checked, one of `sent (box empty)`, `sent (proven)`, `queued (proven)`, `unverified`,
    /// or nil when the pane shows no Claude box and has no transcript (a shell: nothing said).
    /// - The box, read 0.4 s after the key: `empty` means sent (the fast check).
    /// - `draft` at that first read means the key did not take: Enter is pressed again, 3 times
    ///   at most over about 3 s, but only while the box still reads `draft` with that same
    ///   drawn length (a screen length against a screen length; a person who starts typing
    ///   changes it). A draft still there throws "typed but not sent", with the repair.
    /// - `unknown` or `dialog` (a 5-row pane, Claude's own dialogs, `/exit`): never a press, never
    ///   "typed but not sent"; the transcript proof when there is a transcript, else `unverified`.
    /// - With `prove`, the text must also reach the transcript within ``submitProofWait``, as a
    ///   prompt or queued (``ClaudeTranscriptEvidence/submitEvidence``); a new prompt with other
    ///   text throws a distinct error (a lost chunk). A command (`/model`, `!ls`) is proven by
    ///   its own record when there is one, and never fails for lack of one (`/exit`, `/clear`).
    /// - Parameter mayPress: Whether an extra Enter may ever be pressed here: the pane has a
    ///   Claude record, or the app knew an agent there and its box was empty before the send
    ///   (fix round 2, P2-B: a shell program can draw a row the app reads as a draft).
    func confirmSubmit(text: String, since: Double, target: [String: String], transcript: String?, client: SocketClient, prove: Bool, mayPress: Bool = true) throws -> String? {
        let key = text.contains("\n") || text.contains("\r") ? "ctrl+enter" : "enter"
        let surface = target["surface_id"] ?? "?"
        let started = Date()
        // A shell pane (no record, no agent, no draft) is answered at once, as before install A
        // (fix round 2: no 0.4 s per send there).
        if transcript == nil {
            let early = Self.claudeInputBox(target: target, client: client)
            if !early.agent, early.state != "draft" { return nil }
        }
        Thread.sleep(forTimeInterval: 0.4)
        let first = Self.claudeInputBox(target: target, client: client)
        // No answer from the app counts as `unknown`.
        switch first.state ?? "unknown" {
        case "draft":
            // Not a pane known to run Claude: no press and no error.
            guard mayPress else { return "unverified" }
            // The key did not take. Press again only while a later read still shows a draft of
            // that same drawn length (a person who starts typing there changes it).
            var presses = 0
            var state = first
            while presses < 3, Date().timeIntervalSince(started) < Self.submitRetryWindow {
                Thread.sleep(forTimeInterval: 0.6)
                state = Self.claudeInputBox(target: target, client: client)
                guard state.state == "draft", state.length == first.length else { break }
                _ = try? client.sendV2(method: "surface.send_key", params: target.merging(["key": key]) { _, new in new })
                presses += 1
                ClaudeAccountStore.standard().log([ClaudeAccountEvent("submit-retry", [("surface", surface), ("press", String(presses))])])
                Thread.sleep(forTimeInterval: 0.4)
                state = Self.claudeInputBox(target: target, client: client)
                if state.state != "draft" { break }
            }
            if state.state == "draft" {
                throw CLIError(message: "typed but not sent: the text is still in the target's prompt after \(presses) more submit key presses. Repair: cmux send-key --surface \(surface) enter")
            }
        case "empty":
            break
        default:
            // Unknown or a dialog: the box says nothing, so only the transcript can.
            guard let transcript else { return first.agent || first.state == "dialog" ? "unverified" : nil }
            return Self.awaitSubmitProof(text: text, since: since, transcript: transcript, started: started).proven ?? "unverified"
        }
        guard prove, let transcript else { return "sent (box empty)" }
        let proof = Self.awaitSubmitProof(text: text, since: since, transcript: transcript, started: started)
        if let proven = proof.proven { return proven }
        if ClaudeTranscriptEvidence.isCommand(text) { return "sent (box empty)" }
        if proof.sawOther {
            throw CLIError(message: "sent, but the target's transcript holds other text than what was typed (a part may be lost); check the target")
        }
        throw CLIError(message: "typed but not sent: the prompt let it go, but the text is not in the target's transcript after \(Int(Self.submitProofWait)) s. Check the target; to submit what is there: cmux send-key --surface \(surface) enter")
    }

    /// Waits up to ``submitProofWait`` (from `started`) for the text in the transcript. Returns
    /// `sent (proven)` or `queued (proven)`, or nil, and whether a new prompt with other text
    /// was seen meanwhile (a lost chunk). A command waits only as long as the box check (its
    /// record, when there is one, comes at once; `/exit` and `/clear` leave none).
    static func awaitSubmitProof(text: String, since: Double, transcript: String, started: Date) -> (proven: String?, sawOther: Bool) {
        let command = ClaudeTranscriptEvidence.isCommand(text)
        let deadline = started.addingTimeInterval(command ? submitRetryWindow : submitProofWait)
        var sawOther = false
        repeat {
            switch ClaudeTranscriptEvidence.submitEvidence(text: text, since: since, transcriptLines: ClaudeUsageReader.tailLines(ofFileAt: transcript, maxBytes: 524_288)) {
            case .sent: return ("sent (proven)", sawOther)
            case .queued: return ("queued (proven)", sawOther)
            case .differs: sawOther = true
            case .none: break
            }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return (nil, sawOther)
    }

    /// Item 9 for `cmux paste --submit` and `cmux send "...\n"`: checks the submit and prints
    /// what was checked on stderr (`submit check: sent (box empty)`, ...; exit 0 for all four
    /// outcomes). A pane with a Claude box and no hook record still gets the box check; a pane
    /// with neither (a shell) gets nothing, as before. `params` are the resolved `workspace_id`
    /// and `surface_id` of the write.
    /// - Parameter prove: `--prove`: also wait for the transcript proof. A session started
    ///   less than ``submitYoungSession`` ago, or with no prompt in its transcript yet, takes it
    ///   anyway (fix round 1, point 8: a brief to a new seat is the message least to be lost).
    /// - Parameter preSend: The box as read just before the text was typed (``inputTarget(from:)``
    ///   and ``claudeInputBox(target:client:)``); with no Claude record, an extra Enter is pressed
    ///   only when it showed an agent with an empty box (fix round 2, P2-B).
    func verifySubmitIfClaudePane(text: String, since: Double, params: [String: Any], client: SocketClient, prove: Bool, preSend: (state: String?, length: Int?, agent: Bool)?) throws {
        var target = Self.inputTarget(from: params)
        // A ref (`surface:3`) or an index is not the hook store's pane id: the app names it.
        if target["surface_id"].flatMap(UUID.init(uuidString:)) == nil,
           let resolved = (try? client.sendV2(method: "surface.input_state", params: target))?["surface_id"] as? String {
            target["surface_id"] = resolved
        }
        guard let surface = target["surface_id"] else { return }
        let record = Self.claudeSessionRecord(surfaceId: surface)
        let transcript = record?.transcriptPath
        var proves = prove
        if !proves, let record, let transcript {
            let start = Self.claudeSessionProcess(record).flatMap { ClaudeAccountProcessIdentity.startSeconds(of: $0.pid) }.map(Double.init) ?? record.startedAt
            let young = Date().timeIntervalSince1970 - start < Self.submitYoungSession
            // "No prompt yet" means a new seat: a transcript larger than the part read is not
            // one, even when that part holds no prompt (fix round 2, P2-A: three seats of one team
            // of 123 to 209 MB had none in their last 1 MB and took the slow proof).
            let size = ((try? FileManager.default.attributesOfItem(atPath: transcript))?[.size] as? NSNumber)?.uint64Value ?? 0
            let fresh = size <= Self.transcriptTailWindow && !ClaudeTranscriptEvidence.hasPrompt(transcriptLines: ClaudeUsageReader.tailLines(ofFileAt: transcript, maxBytes: Self.transcriptTailWindow))
            proves = young || fresh
        }
        let mayPress = record != nil || (preSend?.agent == true && preSend?.state == "empty")
        guard let outcome = try confirmSubmit(text: text, since: since, target: target, transcript: transcript, client: client, prove: proves, mayPress: mayPress) else { return }
        FileHandle.standardError.write(Data("submit check: \(outcome)\n".utf8))
    }

    /// The part of a transcript read for "no prompt yet", bytes (the reader's own default).
    static let transcriptTailWindow: UInt64 = 1_024 * 1_024

    /// The `window_id`, `workspace_id` and `surface_id` of a resolved write, as strings.
    static func inputTarget(from params: [String: Any]) -> [String: String] {
        var target: [String: String] = [:]
        for key in ["window_id", "workspace_id", "surface_id"] {
            if let value = params[key] as? String { target[key] = value }
        }
        return target
    }

    /// The live Claude session record of a pane, from the hook store; nil for a pane with none.
    static func claudeSessionRecord(surfaceId: String) -> ClaudeHookSessionRecord? {
        liveClaudeSessionRecords().filter { $0.surfaceId.caseInsensitiveCompare(surfaceId) == .orderedSame }
            .max { $0.updatedAt < $1.updatedAt }
    }

    // MARK: `cmux team` (item 1)

    /// `cmux team label`, `status` and `stop` need no app socket; returns false for `start`,
    /// which asks the app for the workspace's name.
    func runVmuxTeamCommandWithoutSocket(commandArgs: [String]) -> Bool {
        let env = ProcessInfo.processInfo.environment
        let teams = VmuxTeamStore.standard()
        // The team store's file verbs (plan, fsck, floors, hook, status): no app needed.
        if runVmuxTeamWithoutApp(commandArgs: commandArgs) { return true }
        switch commandArgs.first {
        case "label":
            // For the wrapper at each launch: the merged BRAIN_SESSION_LABELS, or nothing.
            if let label = Self.vmuxTeamLabel(environment: env, teams: teams) { print(label) }
        case "stop":
            guard let workspace = env["CMUX_WORKSPACE_ID"], !workspace.isEmpty else {
                print("cmux team stop: run it inside a Vmux pane")
                return true
            }
            let stopped = try? teams.stop(workspaceID: workspace, now: Date().timeIntervalSince1970)
            print(stopped.flatMap { $0 }.map { "team \"\($0.name)\" stopped" } ?? "no team is started in this workspace")
        case "idle-gate":
            runVmuxTeamIdleGate(args: Array(commandArgs.dropFirst()))
        case "start", "open", "send", "deliver", "ledger", "idle", "ls", "wait", "close", "watch", "ask", "report", "ack", "adopt", "revive", "mcp", "attach":
            // These need the app socket (`runVmuxTeamManagement`, `runVmuxTeamStart`).
            return false
        default:
            print(Self.vmuxTeamUsage)
        }
        return true
    }

    /// Every `cmux team` verb, one line each.
    static let vmuxTeamUsage = """
    usage: cmux team start --plan <file> [--config <team.toml>] [--no-opus-on-fable-limit] | stop | status | label
           cmux team open <SEAT> [--model <m> | --role <role>] [--brief <file>] [--kind claude] [--cwd <dir>] [--workspace <id>] [--timeout <s>]
                (the first open from a pane makes it the team's lead; the seat gets a unit named after it)
                (refused under 15 GiB free disk, or at or under the memory floor: [watch] open_floor_percent, default 10 %;
                 [floors] memory_percent overrides it)
           cmux team send <SEAT|lead|parent> <text> [--kind note|order|ask|blocked|stop] [--if-idle] [--wait [--timeout <s>]]
                (one message in the app's journal, delivered by the seat's hooks, never typed)
           cmux team ask "<question, options, your pick>"   (an ask to your parent, else the lead)
           cmux team wait [--children any|all|<SEAT>] [--timeout <s>]          (returns on a child's news)
           cmux team deliver <SEAT>          (the nudge: types `vmux: read your orders` once when messages wait)
           cmux team ledger <unit> <event> [hash] [proof] [note] | ledger show | ledger ready
           cmux team idle [--minutes <n>]    | ls [--json]   (one status record per seat)
           cmux team close <SEAT>
           cmux team watch [--every <s>]     (tells a stalled unit's builder and lead, once per limit)
           cmux team plan [set <file> | step <n>]   | fsck   (the lead's plan; rebuild the snapshot from the logs)
           cmux team attach [--config <team.toml>] [--lead <SEAT>] | detach [--config <team.toml>]
                (binds a folder team run by its own scripts, from its team file and its panes; writes nothing in its folder)
           (all read --config, else $VMUX_TEAM_CONFIG, else the started team's file, else run on defaults in --folder,
            else in this pane's team in ~/.vmux/teams (by stable pane id), else in a new team this pane leads)
    """

    /// `cmux team start --plan <file> [--config <team.toml>] [--name <name>] [--no-opus-on-fable-limit]`:
    /// the calling pane becomes the lead of its workspace's team.
    func runVmuxTeamStart(commandArgs: [String], client: SocketClient) throws {
        let env = ProcessInfo.processInfo.environment
        guard let workspace = env["CMUX_WORKSPACE_ID"], !workspace.isEmpty, let surface = env["CMUX_SURFACE_ID"], !surface.isEmpty,
              let stable = env["CMUX_STABLE_SURFACE_ID"], !stable.isEmpty else {
            throw CLIError(message: "cmux team start: run it inside the lead's Vmux pane")
        }
        guard let planArg = optionValue(commandArgs, name: "--plan") else { throw CLIError(message: "cmux team start: --plan <file> is required") }
        let plan = ((planArg as NSString).expandingTildeInPath as NSString).standardizingPath
        let absolute = plan.hasPrefix("/") ? plan : (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(plan)
        guard FileManager.default.isReadableFile(atPath: absolute) else { throw CLIError(message: "cmux team start: cannot read the plan file \(absolute)") }
        var name = optionValue(commandArgs, name: "--name")
        if name == nil, let listed = try? client.sendV2(method: "workspace.list"), let workspaces = listed["workspaces"] as? [[String: Any]] {
            name = workspaces.first { ($0["id"] as? String)?.caseInsensitiveCompare(workspace) == .orderedSame }?["title"] as? String
        }
        let team = VmuxTeam(name: name ?? "Vmux team", leadStableSurfaceID: stable, leadSurfaceID: surface, workspaceID: workspace,
                            planPath: absolute, startedAt: Date().timeIntervalSince1970,
                            opusOnFableLimit: commandArgs.contains("--no-opus-on-fable-limit") ? false : nil,
                            configPath: try optionValue(commandArgs, name: "--config").map { path in
                                let full = ((path as NSString).expandingTildeInPath as NSString).standardizingPath
                                let absolute = full.hasPrefix("/") ? full : FileManager.default.currentDirectoryPath + "/" + full
                                guard FileManager.default.isReadableFile(atPath: absolute) else { throw CLIError(message: "cmux team start: cannot read the team file \(absolute)") }
                                return absolute
                            })
        do {
            try VmuxTeamStore.standard().start(team)
        } catch VmuxTeamError.otherLead(let other, let lead) {
            throw CLIError(message: "cmux team start: team \"\(other)\" already runs in this workspace, led by pane \(lead.prefix(8)); stop it first")
        }
        ClaudeAccountStore.standard().log([ClaudeAccountEvent("team-start", [("team", team.name), ("lead", stable), ("workspace", workspace)])])
        print("team \"\(team.name)\" started; this pane leads it. Seats: every other Claude pane of this workspace. Brain label: \(team.label ?? "none"). Fable limit: \(team.switchesToOpusOnFableLimit ? "Opus in place" : "today's switch").")
    }

    /// The `BRAIN_SESSION_LABELS` value for a launch in this pane: the existing value with the
    /// team's label added, or nil outside a started team. A team whose stored workspace is
    /// stale (a Vmux restart) is found again by its lead pane's processes.
    static func vmuxTeamLabel(environment env: [String: String], teams: VmuxTeamStore) -> String? {
        guard let workspace = env["CMUX_WORKSPACE_ID"], !workspace.isEmpty else { return nil }
        var team = teams.team(workspaceID: workspace)
        if team == nil {
            for started in teams.teams() {
                let found = ClaudeAccountProcessIdentity.processes(where: "CMUX_STABLE_SURFACE_ID", equals: started.leadStableSurfaceID, keeping: ["CMUX_WORKSPACE_ID", "CMUX_SURFACE_ID"]).first
                guard let now = found?.environment["CMUX_WORKSPACE_ID"], now.caseInsensitiveCompare(workspace) == .orderedSame else { continue }
                teams.refresh(leadStableSurfaceID: started.leadStableSurfaceID, workspaceID: now, leadSurfaceID: found?.environment["CMUX_SURFACE_ID"] ?? started.leadSurfaceID)
                team = teams.team(workspaceID: workspace)
                break
            }
        }
        guard let label = team?.label else { return nil }
        return VmuxTeamStore.mergedLabels(existing: env["BRAIN_SESSION_LABELS"], adding: label)
    }

    /// The team of the caller's workspace: lead, seats with their state, and the seats whose
    /// Claude process does not carry the team's brain label yet (they get it at their next start).
    func vmuxTeamStatusText(environment env: [String: String], teams: VmuxTeamStore) -> String {
        let records = Self.liveClaudeSessionRecords()
        Self.refreshVmuxTeams(records)
        guard let workspace = env["CMUX_WORKSPACE_ID"], let team = teams.team(workspaceID: workspace) else {
            let started = teams.teams().map { "\"\($0.name)\" (workspace \($0.workspaceID.prefix(8)))" }
            return "no team is started in this workspace" + (started.isEmpty ? "" : "; started teams: " + started.joined(separator: ", "))
        }
        let time = DateFormatter()
        time.dateFormat = "d MMM HH:mm"
        var lines = ["team \"\(team.name)\", started \(time.string(from: Date(timeIntervalSince1970: team.startedAt))), plan \(team.planPath)",
                     "Fable limit: \(team.switchesToOpusOnFableLimit ? "Opus in place" : "today's switch")"]
        var missing: [String] = []
        let label = team.label ?? ""
        for record in records where record.workspaceId.caseInsensitiveCompare(team.workspaceID) == .orderedSame {
            let isLead = record.stableSurfaceId?.caseInsensitiveCompare(team.leadStableSurfaceID) == .orderedSame
            let process = Self.claudeSessionProcess(record)
            let labels = process.flatMap { ClaudeAccountProcessIdentity.readArguments(of: $0.pid, keeping: ["BRAIN_SESSION_LABELS"])?.environment["BRAIN_SESSION_LABELS"] } ?? ""
            let hasLabel = labels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.contains(label)
            if !hasLabel { missing.append(String(record.surfaceId.prefix(8))) }
            let state = record.agentLifecycle.map { "\($0)" } ?? "unknown"
            let account = process?.environment?[ClaudeAccountStore.chosenVariable] ?? "?"
            lines.append("\(isLead ? "lead" : "seat") \(record.surfaceId.prefix(8)) session \(record.sessionId.prefix(8)) \(state), account \(account)\(hasLabel ? "" : ", no brain label yet")")
        }
        lines.append(missing.isEmpty ? "brain label: every seat has it" : "without the brain label (until their next start): " + missing.joined(separator: ", "))
        return lines.joined(separator: "\n")
    }
}
