import CMUXAgentLaunch
import Darwin
import Foundation

// MARK: - `cmux team mcp` (DESIGN.md §1 MCP server, §4 unit 6)
//
// The team's stdio MCP server: seven team_* tools, each its CLI verb. The tool list, the
// argument -> words mapping and the JSON-RPC exchange are pure (CMUXAgentLaunch
// `VmuxTeamMCP`, `VmuxTeamMCPServer`); this file only runs them. A tool call is one or more
// `cmux team <verb>` processes of this same binary, with the server's global options (socket)
// and team options (--config, --folder), in the server's environment and folder, so each verb
// sees the pane that started the client (TEAM_SEAT, CMUX_STABLE_SURFACE_ID, the controlling
// terminal) exactly as a typed command does. A verb that exits (refusal, exit 2) ends its own
// process, never the server.
// - Calls run in parallel, one worker thread each; replies are written whole, one line each,
//   under one lock. `notifications/cancelled` stops that call's process (SIGTERM) and drops its
//   reply. End of input (the client left) stops every running call, then the server exits.
// - A run's stdout and stderr go to one private file, read once the process exits: a detached
//   child the verb starts (a wake) may keep the descriptor, so the server never waits on EOF.
// - The child's stdin is /dev/null: it must never read the JSON-RPC stream.
// - Each run is capped (a wait at its timeout + 60 s, any other verb 300 s): a stuck verb ends
//   as `[exit 143: failed]`, never a hung tool. Memory: one call's output at a time per worker.

extension CMUXCLI {
    /// `cmux team mcp`: serves the seven team tools on stdin/stdout until the client closes
    /// stdin. `files` is unused: each call's verb finds its own team, as a typed one does.
    func runVmuxTeamMCP(args: [String], files: VmuxTeamFiles, client: SocketClient) throws {
        _ = files
        let executable = CommandLine.arguments[0].hasPrefix("/") ? CommandLine.arguments[0] : (Bundle.main.executablePath ?? CommandLine.arguments[0])
        var globals = Self.vmuxTeamMCPGlobals(CommandLine.arguments)
        if !globals.contains(where: { $0 == "--socket" || $0.hasPrefix("--socket=") }) { globals = ["--socket", client.socketPath] + globals }
        // Lean while idle (on in every agent session by default): each verb connects on its
        // own, so the app connection the CLI opened for this command is not held.
        client.close()
        var teamOptions: [String] = []
        for name in ["--config", "--folder"] {
            if let value = optionValue(args, name: name) { teamOptions += [name, value] }
        }
        let host = VmuxTeamMCPHost(executable: executable, prefix: globals + ["team"], teamOptions: teamOptions) { [self] in
            (try? vmuxTeamFiles(teamOptions)).flatMap(Self.vmuxTeamClaimedSeat)
        }
        host.serve(version: resolvedVersionInfo()["CFBundleShortVersionString"] ?? "dev")
    }

    /// The global options before `team mcp` in `arguments` (argv[0] first), `--json` left out:
    /// a verb's text answer is what the model reads.
    static func vmuxTeamMCPGlobals(_ arguments: [String]) -> [String] {
        var globals: [String] = []
        var index = 1
        while index < arguments.count, arguments[index] != "team" {
            let name = arguments[index].split(separator: "=", maxSplits: 1).first.map(String.init) ?? ""
            if valueTakingGlobalOptionNames.contains(name), !arguments[index].contains("="), index + 1 < arguments.count {
                globals += [arguments[index], arguments[index + 1]]
                index += 2
                continue
            }
            if arguments[index] != "--json" { globals.append(arguments[index]) }
            index += 1
        }
        return globals
    }
}

/// Runs the tool calls of one `cmux team mcp` server as `cmux team` processes.
final class VmuxTeamMCPHost: @unchecked Sendable {
    /// The longest a verb other than `wait` may run, seconds.
    static let verbCap: TimeInterval = 300
    /// Added to a wait's own timeout before it is stopped, seconds.
    static let waitGrace: TimeInterval = 60
    /// The longest request line read, bytes (a larger one is answered with an error).
    static let maximumLineBytes = 4 << 20

    private let executable: String
    /// Words before the verb: global options, then `team`.
    private let prefix: [String]
    /// `--config` / `--folder` as the server was given them, after the verb's words.
    private let teamOptions: [String]
    /// The calling pane's seat now (it may join a team after the server started).
    private let caller: () -> String?
    /// Guards `running`, `cancelled` and stdout.
    private let lock = NSLock()
    /// The process of each call now running, by request key.
    private var running: [String: Process] = [:]
    /// Calls the client cancelled: their reply is dropped.
    private var cancelled: Set<String> = []
    private let calls = DispatchGroup()

    /// A host that runs `executable prefix <verb words> teamOptions`.
    init(executable: String, prefix: [String], teamOptions: [String], caller: @escaping () -> String?) {
        self.executable = executable
        self.prefix = prefix
        self.teamOptions = teamOptions
        self.caller = caller
    }

    /// Reads requests until end of input, answering each; then stops every running call and
    /// waits for its worker. Lines are bounded: a longer one is answered with an error.
    func serve(version: String) {
        let server = VmuxTeamMCPServer(version: version)
        var reader = BrowserReplMCPLineReader(maximumLineBytes: Self.maximumLineBytes)
        while let line = reader.nextLine() {
            guard case .text(let text) = line else {
                write(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32_600, "message": "Request too large: at most 4 MiB a line"] as [String: Any]])
                continue
            }
            switch server.handle(line: text) {
            case .reply(let message): write(message)
            case .ignore: break
            case .cancel(let key): cancel(key)
            case let .call(id, key, tool, arguments):
                calls.enter()
                Thread.detachNewThread { [self] in
                    defer { calls.leave() }
                    answer(id: id, key: key, tool: tool, arguments: arguments)
                }
            }
        }
        lock.lock()
        let left = Array(running.values)
        cancelled.formUnion(running.keys)
        lock.unlock()
        left.forEach { $0.terminate() }
        calls.wait()
    }

    /// Runs one call's verbs in order and writes its reply, unless the call was cancelled.
    private func answer(id: Any, key: String, tool: String, arguments: [String: Any]) {
        let reply: (text: String, isError: Bool)
        switch VmuxTeamMCP.runs(tool: tool, arguments: arguments, caller: tool == "team_task" ? caller() : nil) {
        case .failure(let refusal):
            reply = (refusal.text, true)
        case .success(let runs):
            var outcomes: [VmuxTeamMCP.Outcome] = []
            for run in runs {
                guard !isCancelled(key) else { break }
                outcomes.append(execute(run, key: key))
            }
            reply = VmuxTeamMCP.result(outcomes)
        }
        lock.lock()
        let dropped = cancelled.remove(key) != nil
        lock.unlock()
        if !dropped { write(VmuxTeamMCPServer.toolReply(id: id, text: reply.text, isError: reply.isError)) }
    }

    /// Runs `cmux team <run.words> <team options>` to its end (or its cap) and returns what it
    /// printed and its status. A plan text goes through a private file, removed after.
    private func execute(_ run: VmuxTeamMCP.Run, key: String) -> VmuxTeamMCP.Outcome {
        let scratch = NSTemporaryDirectory() + "vmux-team-mcp-\(getpid())-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: scratch) }
        var words = run.words
        do {
            try FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            if let text = run.planText {
                try text.write(toFile: scratch + "/plan.md", atomically: false, encoding: .utf8)
                words.append(scratch + "/plan.md")
            }
            FileManager.default.createFile(atPath: scratch + "/output", contents: nil)
            let output = try FileHandle(forWritingTo: URL(fileURLWithPath: scratch + "/output"))
            defer { try? output.close() }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = prefix + words + teamOptions
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = output
            try process.run()
            // Registered only once launched: `terminate()` on a process not launched throws.
            lock.lock()
            running[key] = process
            let stopNow = cancelled.contains(key)
            lock.unlock()
            defer {
                lock.lock()
                running[key] = nil
                lock.unlock()
            }
            if stopNow { process.terminate() }
            let cap = words.first == "wait" ? TimeInterval(VmuxTeamMCP.waitCap) + Self.waitGrace : Self.verbCap
            let timer = DispatchWorkItem { [weak process] in process?.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + cap, execute: timer)
            process.waitUntilExit()
            timer.cancel()
            let printed = String(decoding: (try? Data(contentsOf: URL(fileURLWithPath: scratch + "/output"))) ?? Data(), as: UTF8.self)
            let status = process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
            return VmuxTeamMCP.Outcome(output: printed, status: status)
        } catch {
            return VmuxTeamMCP.Outcome(output: "cmux team \(words.first ?? ""): could not run: \(error)", status: 1)
        }
    }

    /// Stops the call `key`: its reply is dropped and its process ended.
    private func cancel(_ key: String) {
        lock.lock()
        cancelled.insert(key)
        let process = running[key]
        lock.unlock()
        process?.terminate()
    }

    /// Whether the client cancelled the call `key`.
    private func isCancelled(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled.contains(key)
    }

    /// Writes one message as one line on stdout, whole, under the lock.
    private func write(_ message: [String: Any]) {
        let data = Data((VmuxTeamMCPServer.encode(message) + "\n").utf8)
        lock.lock()
        defer { lock.unlock() }
        FileHandle.standardOutput.write(data)
    }
}
