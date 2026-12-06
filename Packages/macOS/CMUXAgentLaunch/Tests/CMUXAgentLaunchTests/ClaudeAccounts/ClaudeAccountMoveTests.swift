import CMUXAgentLaunch
import Foundation
import Testing

/// Step 4 (decision and command half; the wrapper half runs in
/// tests/test_claude_wrapper_account_switch.py): a real limit marks the account out first and
/// moves the session; a burst 429 or an overloaded server moves nothing (amendment A); every
/// event is one log line (amendment D); the switch off gives today's behaviour.
@Suite("ClaudeAccountMove")
struct ClaudeAccountMoveTests {
    typealias F = ClaudeAccountFixtures
    static let session = "6fdd5a56-9455-4376-888b-f5e09774c0dc"

    /// A parked entry for `session` (unused when the session moves).
    static func parking(from: String) -> ClaudeParkedSession {
        ClaudeParkedSession(session: session, from: from, workspaceID: "w", surfaceID: "p", command: "claude --resume x", at: F.captureTime)
    }

    /// Step 0's real situation: slots 1 and 2 out, slot 3 empty, default at 59 %.
    static let realProbes = TableProber(answers: [
        "default": ClaudeAccountProbe.classify([F.probeDefault]),
        "1": ClaudeAccountProbe.classify([F.probeSlot1]),
        "2": ClaudeAccountProbe.classify([F.probeSlot2]),
        "3": ClaudeAccountProbe.classify([F.probeSlot3]),
    ])

    @Test("The real slot-1 limit: slot 1 marked out until 15 Nov 03:00 first, then the move to the default login")
    func realLimitMoves() throws {
        let accounts = try TempAccounts(slots: 3)
        let service = accounts.service(prober: Self.realProbes, clock: FakeClock(F.captureTime))
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        let path = try accounts.write(lines: [F.transcriptUserPrompt, F.transcriptRealLimit], name: "real")
        let outcome = service.handleFailure(transcriptPath: path, session: Self.session, environment: accounts.environment(on: slot1), parking: Self.parking(from: "1"))
        // Comfortable ones: the default (41 % left, resets 17 Nov) and slot 3 (100 %, 19 Nov).
        // The default's week resets first, so its tokens are used first.
        guard case let .move(recordID, target) = outcome else {
            Issue.record("expected a move, got \(outcome)")
            return
        }
        #expect(recordID == "b3af5b55-95a3-47c0-be52-b2931e47634c")
        #expect(target.id == "default")
        let state = accounts.store.peekState()
        #expect(state.slots["1"]?.outUntil == F.resetSlot1)
        #expect(state.placements[Self.session] == "default")
        // One line per event, in order: the mark-out comes before the move.
        let kinds = accounts.log.map { $0.split(separator: " ")[1] }
        #expect(kinds.first == "setting")
        let markOut = try #require(kinds.firstIndex(of: "mark-out"))
        let move = try #require(kinds.firstIndex(of: "move"))
        #expect(markOut < move)
        #expect(accounts.log.contains { $0.hasSuffix("move session=\(Self.session) from=1 to=default") })
        // Slot 1 itself was never probed (it is out); slots 2 was probed and found out too.
        #expect(!accounts.log.contains { $0.contains("probe slot=1 ") })
        #expect(accounts.store.peekState().slots["2"]?.outUntil == F.resetSlot2)
    }

    @Test("Without the default login in the pool the same limit goes to slot 3")
    func realLimitMovesToSlot3() throws {
        let accounts = try TempAccounts(slots: 3, includeDefault: false)
        let service = accounts.service(prober: Self.realProbes, clock: FakeClock(F.captureTime))
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        let path = try accounts.write(lines: [F.transcriptRealLimit], name: "real3")
        guard case let .move(_, target) = service.handleFailure(transcriptPath: path, session: Self.session, environment: accounts.environment(on: slot1), parking: Self.parking(from: "1")) else {
            Issue.record("expected a move")
            return
        }
        #expect(target.id == "3")
    }

    @Test("Amendment A: a burst 429 or an overloaded server moves nothing and marks nothing", arguments: [F.transcriptBurst429, F.transcriptOverloaded])
    func transientMovesNothing(line: String) throws {
        let accounts = try TempAccounts(slots: 3)
        let service = accounts.service(prober: Self.realProbes, clock: FakeClock(F.captureTime))
        let slot3 = try #require(accounts.store.pool().first { $0.id == "3" })
        let path = try accounts.write(lines: [line], name: "transient")
        #expect(service.handleFailure(transcriptPath: path, session: Self.session, environment: accounts.environment(on: slot3), parking: Self.parking(from: "3")) == .ignored("not a usage limit"))
        let state = accounts.store.peekState()
        #expect(state.slots["3"]?.outUntil == nil)
        #expect(state.decisions.isEmpty && state.placements.isEmpty)
        #expect(accounts.log.contains { $0.contains(" ignored session=\(Self.session) slot=3 reason=") })
        #expect(!accounts.log.contains { $0.contains(" probe ") })
    }

    @Test("The hook running twice for one failure moves the session once")
    func duplicateHookMovesOnce() throws {
        let accounts = try TempAccounts(slots: 3)
        let service = accounts.service(prober: Self.realProbes, clock: FakeClock(F.captureTime))
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        let path = try accounts.write(lines: [F.transcriptRealLimit], name: "dup")
        _ = service.handleFailure(transcriptPath: path, session: Self.session, environment: accounts.environment(on: slot1), parking: Self.parking(from: "1"))
        let again = service.handleFailure(transcriptPath: path, session: Self.session, environment: accounts.environment(on: slot1), parking: Self.parking(from: "1"))
        guard case .alreadyDecided = again else {
            Issue.record("second hook decided again: \(again)")
            return
        }
        #expect(accounts.log.filter { $0.contains(" move ") }.count == 1)
    }

    @Test("A dead login is marked, skipped, and the session moves")
    func loginDeadMoves() throws {
        let accounts = try TempAccounts(slots: 3, includeDefault: false)
        let service = accounts.service(prober: Self.realProbes, clock: FakeClock(F.captureTime))
        let slot3 = try #require(accounts.store.pool().first { $0.id == "3" })
        let path = try accounts.write(lines: [F.transcriptLoginDead], name: "login")
        let outcome = service.handleFailure(transcriptPath: path, session: Self.session, environment: accounts.environment(on: slot3), parking: Self.parking(from: "3"))
        // 1 and 2 are out (probed), 3's login is dead: nothing left, the session parks.
        guard case .parked = outcome else {
            Issue.record("expected a park, got \(outcome)")
            return
        }
        #expect(accounts.store.peekState().slots["3"]?.needsLoginSince == F.captureTime)
        #expect(accounts.log.contains { $0.contains(" needs-login session=\(Self.session) slot=3 reason=authentication_failed") })
    }

    @Test("D: with the switch off nothing is picked, moved or decided; the team pauses as today")
    func switchOff() throws {
        let accounts = try TempAccounts(slots: 3, enabled: false)
        let service = accounts.service(prober: Self.realProbes, clock: FakeClock(F.captureTime))
        let path = try accounts.write(lines: [F.transcriptRealLimit], name: "off")
        #expect(service.accountForLaunch(session: "s", environment: [:]) == nil)
        #expect(service.handleFailure(transcriptPath: path, session: Self.session, environment: [:], parking: Self.parking(from: "default")) == .ignored("switch off or no slot folders"))
        #expect(service.teamVerdict(recordID: "b3af5b55-95a3-47c0-be52-b2931e47634c", transcriptPath: path) == .pauseAsToday)
        #expect(accounts.store.peekState() == ClaudeAccountState())
    }

    @Test("Team verdict: wait for the mover, then moved once with a rebind, else today's pause")
    func teamVerdict() throws {
        let accounts = try TempAccounts(slots: 3)
        let clock = FakeClock(1_794_496_406.598 + 5)
        let service = accounts.service(prober: Self.realProbes, clock: clock)
        let record = "b3af5b55-95a3-47c0-be52-b2931e47634c"
        let path = try accounts.write(lines: [F.transcriptRealLimit], name: "team")
        // Fresh real limit, no decision yet: wait instead of pausing.
        #expect(service.teamVerdict(recordID: record, transcriptPath: path) == .wait)
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        _ = service.handleFailure(transcriptPath: path, session: Self.session, environment: accounts.environment(on: slot1), parking: Self.parking(from: "1"))
        #expect(service.teamVerdict(recordID: record, transcriptPath: path) == .wait)
        service.finishMove(recordID: record, error: nil)
        #expect(service.teamVerdict(recordID: record, transcriptPath: path) == .moved(rebindSince: clock.now))
        service.acknowledge(recordID: record)
        #expect(service.teamVerdict(recordID: record, transcriptPath: path) == .moved(rebindSince: nil))
        // A burst 429 never waits; a limit nobody decided in time pauses as today.
        let burst = try accounts.write(lines: [F.transcriptBurst429], name: "team-burst")
        #expect(service.teamVerdict(recordID: "aaaaaaaa-0000-4000-8000-000000000429", transcriptPath: burst) == .pauseAsToday)
        let late = try accounts.write(lines: [F.transcriptModelLimit], name: "team-late")
        #expect(service.teamVerdict(recordID: "aaaaaaaa-0000-4000-8000-0000000000ff", transcriptPath: late) == .wait)
        clock.set(1_794_499_200 + 61)
        #expect(service.teamVerdict(recordID: "aaaaaaaa-0000-4000-8000-0000000000ff", transcriptPath: late) == .pauseAsToday)
    }

    @Test("A move the CLI could not carry out pauses the team as today")
    func failedMovePauses() throws {
        let accounts = try TempAccounts(slots: 3)
        let service = accounts.service(prober: Self.realProbes, clock: FakeClock(F.captureTime))
        let slot1 = try #require(accounts.store.pool().first { $0.id == "1" })
        let path = try accounts.write(lines: [F.transcriptRealLimit], name: "fail")
        guard case let .move(record, _) = service.handleFailure(transcriptPath: path, session: Self.session, environment: accounts.environment(on: slot1), parking: Self.parking(from: "1")) else {
            Issue.record("expected a move")
            return
        }
        service.finishMove(recordID: record, error: "respawn refused")
        #expect(service.teamVerdict(recordID: record, transcriptPath: path) == .pauseAsToday)
        #expect(accounts.log.contains { $0.contains(" move-failed session=\(Self.session) reason=\"respawn refused\"") })
    }

    // MARK: Command

    static let launch = ["/Users/u/.local/bin/claude", "--model", "claude-opus-5-5", "--permission-mode", "bypassPermissions", "--effort", "high", "--append-system-prompt", "You are W-1.", "--mcp-config", "/tmp/team.json"]

    @Test("The respawn resumes the same session id with its flags, the message, and the new slot")
    func resumeCommand() throws {
        // The mover's environment is the app's hook delivery one: short PATH (review P1-4).
        let appEnvironment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "ANTHROPIC_API_KEY": "x", "CMUX_COMPUTER_USE_MCP_DISABLED": "1"]
        let resume = try #require(ClaudeAccountMoveCommand.resumeCommand(
            sessionID: Self.session, executablePath: Self.launch[0], launchArguments: Self.launch, launcher: nil,
            permissionMode: nil, workingDirectory: "/work/proj", environment: appEnvironment, pathFirst: "/App/bin"))
        for piece in ["--resume", Self.session, "claude-opus-5-5", "bypassPermissions", "--effort", "high", "You are W-1.", "/tmp/team.json", "continue where you stopped."] {
            #expect(resume.contains(piece), "missing \(piece)")
        }
        #expect(resume.hasPrefix("export PATH='/App/bin':\"$PATH\"; export CMUX_COMPUTER_USE_MCP_DISABLED='1'; cd -- '/work/proj' && "))
        #expect(!resume.contains("/usr/sbin:/sbin"), "the app's PATH must not reach the respawn")
        #expect(!resume.contains("ANTHROPIC_API_KEY"))
    }

    /// Runs a start command with a person's login shell whose profile adds `/person/bin`.
    static func runStart(_ start: String) throws -> String {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "export PATH=/person/bin:$PATH\n".write(to: home.appendingPathComponent(".bash_profile"), atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", start]
        process.environment = ["HOME": home.path, "SHELL": "/bin/bash", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", ClaudeAccountStore.slotVariable: "/stale/slot"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test("The start command runs in the person's login shell: their PATH, app bin first, the new slot")
    func startCommandUsesPersonShell() throws {
        let probe = #"export PATH='/App/bin':"$PATH"; printf '%s|%s|%s' "$PATH" "${CLAUDE_SECURESTORAGE_CONFIG_DIR-unset}" "$VMUX_CLAUDE_ACCOUNT""#
        let slot3 = ClaudeAccount(id: "3", directory: "/Users/u/.vmux/claude-accounts/3")
        let fields = try Self.runStart(ClaudeAccountMoveCommand.startCommand(resume: probe, on: slot3)).split(separator: "|").map(String.init)
        #expect(fields.count == 3)
        #expect(fields.first?.hasPrefix("/App/bin:/person/bin:") == true, "PATH: \(fields.first ?? "")")
        #expect(Array(fields.dropFirst()) == ["/Users/u/.vmux/claude-accounts/3", "3"])
        let onDefault = try Self.runStart(ClaudeAccountMoveCommand.startCommand(resume: probe, on: .defaultLogin)).split(separator: "|").map(String.init)
        #expect(Array(onDefault.dropFirst()) == ["unset", "default"])
    }

    /// Runs the real respawn command for a captured `~/.local/bin/claude` launch in a pane
    /// whose login shell puts a plain `claude` first on PATH (the 13 Nov finding), and
    /// returns which program was started, with the account it saw: `<name>|<slot dir>`.
    /// - Parameters:
    ///   - shim: Whether the pane's `CMUX_CLAUDE_WRAPPER_SHIM` file exists and is executable.
    ///   - bundled: Whether the app's `cmux-claude-wrapper` sits beside `CMUX_BUNDLED_CLI_PATH`.
    static func startedProgram(shim: Bool, bundled: Bool) throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-wrap-\(UUID().uuidString)")
        let person = root.appendingPathComponent("person"), app = root.appendingPathComponent("App/bin"), work = root.appendingPathComponent("work")
        for dir in [person, app, work] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        let out = root.appendingPathComponent("started").path
        // Each stand-in records its name and the account variable, nothing else.
        func install(_ name: String, at url: URL) throws {
            try "#!/bin/sh\nprintf '%s|%s' \(name) \"${CLAUDE_SECURESTORAGE_CONFIG_DIR-unset}\" > '\(out)'\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        try install("plain", at: person.appendingPathComponent("claude"))
        let shimURL = root.appendingPathComponent("shim-claude")
        if shim { try install("shim", at: shimURL) }
        if bundled { try install("bundled", at: app.appendingPathComponent("cmux-claude-wrapper")) }
        try "export PATH='\(person.path)':$PATH\n".write(to: root.appendingPathComponent(".bash_profile"), atomically: true, encoding: .utf8)
        let resume = try #require(ClaudeAccountMoveCommand.resumeCommand(
            sessionID: session, executablePath: launch[0], launchArguments: launch, launcher: nil,
            permissionMode: nil, workingDirectory: work.path, environment: [:], pathFirst: app.path))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", ClaudeAccountMoveCommand.startCommand(resume: resume, on: ClaudeAccount(id: "3", directory: "/slots/3"))]
        // The pane's variables as the app sets them; the shim variable is set even when its
        // file is gone (a temporary folder emptied by the system).
        process.environment = [
            "HOME": root.path, "SHELL": "/bin/bash", "PATH": "/usr/bin:/bin",
            "CMUX_CLAUDE_WRAPPER_SHIM": shimURL.path, "CMUX_BUNDLED_CLI_PATH": app.appendingPathComponent("cmux").path,
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return (try? String(contentsOfFile: out, encoding: .utf8)) ?? "nothing started"
    }

    @Test("The respawn starts Claude through the pane's wrapper shim, never the plain claude on PATH, on the new slot")
    func respawnUsesWrapperShim() throws {
        #expect(try Self.startedProgram(shim: true, bundled: true) == "shim|/slots/3")
    }

    @Test("Without an executable shim the respawn uses the app's bundled wrapper, then the claude on PATH")
    func respawnFallsBackToBundledWrapper() throws {
        #expect(try Self.startedProgram(shim: false, bundled: true) == "bundled|/slots/3")
        #expect(try Self.startedProgram(shim: false, bundled: false) == "plain|/slots/3")
    }

    @Test("A launcher-owned session (cmux claude-teams) is not moved by hand")
    func launcherSessionNotMoved() {
        #expect(ClaudeAccountMoveCommand.resumeCommand(sessionID: Self.session, executablePath: "/x/cmux", launchArguments: ["/x/cmux", "claude-teams"], launcher: "claudeTeams", permissionMode: nil, workingDirectory: nil, environment: [:]) == nil)
    }

    @Test("A restore after a move keeps the new account and drops the one-time message")
    func restoreKeepsNewSlot() throws {
        let captured = AgentLaunchEnvironmentPolicy().selectedEnvironment(
            from: ["CLAUDE_SECURESTORAGE_CONFIG_DIR": "/s/3", "VMUX_CLAUDE_ACCOUNT": "3", "CLAUDE_CODE_OAUTH_TOKEN": "secret"], kind: "claude")
        #expect(captured["CLAUDE_SECURESTORAGE_CONFIG_DIR"] == "/s/3")
        #expect(captured["VMUX_CLAUDE_ACCOUNT"] == "3")
        #expect(captured["CLAUDE_CODE_OAUTH_TOKEN"] == nil)
        let defaultCapture = AgentLaunchEnvironmentPolicy().selectedEnvironment(from: ["VMUX_CLAUDE_ACCOUNT": "default"], kind: "claude")
        #expect(defaultCapture == ["VMUX_CLAUDE_ACCOUNT": "default"])
        // The moved process's own argv carries the message; cmux's restore drops prompts.
        let movedArgv = ["/u/claude", "--resume", Self.session, "--model", "claude-opus-5-5", ClaudeAccountService.movedMessage]
        let restored = try #require(AgentResumeArgv().builtInKind(kind: "claude", sessionId: Self.session, executablePath: movedArgv[0], arguments: movedArgv))
        #expect(restored.contains("claude-opus-5-5"))
        #expect(!restored.contains(ClaudeAccountService.movedMessage))
    }
}
