import ArgumentParser
import CmuxSettings
import Foundation

/// `cmux helper`, declared for completion and suggestions; the legacy runner
/// dispatches it (see CMUXCLI.runHelperCommand).
struct HelperCommand: SharedLegacyFacadeCommand {
    @Argument(parsing: .captureForPassthrough, completion: .list(["launch", "report", "help", "list"]))
    var arguments: [String] = []
    static let configuration = CommandConfiguration(commandName: "helper", helpNames: [])
}

/// `cmux helper`: an agent starts a helper in its own persistent workspace and
/// the helper's report, request for help and exit code come back to that
/// agent as agent messages on one thread, the launch id.
///
/// The launch record has two copies: the helper's own command line (it runs
/// as `cmux helper run --launch <id> --parent <surface> --name <name> -- <cmd>`
/// inside the helper's daemon session, so it outlives app restarts), and a
/// JSON file under the CLI state folder for `cmux helper list`.
extension CMUXCLI {
    static let helperUsage = """
    Usage: cmux helper launch [--name <name>] [--parent <surface>] [--cwd <path>] [--] <command>
           cmux helper report <text>
           cmux helper help <text>
           cmux helper list

    launch  Start <command> in a new persistent workspace as a helper of the
            calling agent's surface, or of --parent. Prints the launch id: every
            result the helper sends to its parent uses it as the message thread.
    report  Inside a helper: send <text> to the parent as a report.
    help    Inside a helper: ask the parent for help with <text>.
    list    Show recorded helper launches, newest first.

    When the helper's command exits, its exit code is sent to the parent.
    """

    /// Environment a helper's command runs with; `report` and `help` read it.
    static let helperLaunchEnvironmentKey = "CMUX_HELPER_LAUNCH_ID"
    static let helperParentEnvironmentKey = "CMUX_HELPER_PARENT"
    static let helperNameEnvironmentKey = "CMUX_HELPER_NAME"

    /// How the exit message is retried while the app is not answering:
    /// every 5 s for at most 10 minutes.
    static let helperExitSendAttempts = 120
    static let helperExitSendInterval: TimeInterval = 5

    /// Dispatches `cmux helper <verb>`.
    func runHelperCommand(commandArgs: [String], client: SocketClient, jsonOutput: Bool) throws {
        guard let verb = commandArgs.first?.lowercased(), !Self.agentMessageRequestsHelp(commandArgs) else {
            print(Self.helperUsage)
            return
        }
        let rest = Array(commandArgs.dropFirst())
        switch verb {
        case "launch":
            try runHelperLaunch(rest, client: client, jsonOutput: jsonOutput)
        case "report", "help":
            try runHelperMessage(kind: verb, words: rest, client: client, jsonOutput: jsonOutput)
        case "list":
            try runHelperList(jsonOutput: jsonOutput)
        case "run":
            runHelperWrapper(rest)
        default:
            throw CLIError(message: Self.helperUsage)
        }
    }

    /// One helper launch, as recorded on disk and printed by `launch` and `list`.
    struct HelperLaunchRecord: Codable, Equatable {
        var launchId: String
        var name: String
        var parentSurfaceId: String
        var parentWorkspaceId: String?
        var parentSessionId: String?
        var helperWorkspaceId: String?
        var helperSurfaceId: String?
        var command: String
        var createdAt: Date
    }

    /// Parsed `cmux helper launch` options; the command is every word after
    /// the options (or after `--`), joined by spaces and run by /bin/sh.
    struct HelperLaunchArguments: Equatable {
        var name: String?
        var parent: String?
        var cwd: String?
        var command: String
    }

    static func parseHelperLaunchArguments(_ args: [String]) throws -> HelperLaunchArguments {
        var parsed = HelperLaunchArguments(name: nil, parent: nil, cwd: nil, command: "")
        var index = 0
        while index < args.count {
            let arg = args[index]
            if arg == "--" {
                index += 1
                break
            }
            guard ["--name", "--parent", "--cwd"].contains(arg) else { break }
            guard index + 1 < args.count else { throw CLIError(message: helperUsage) }
            let value = args[index + 1]
            switch arg {
            case "--name": parsed.name = value
            case "--parent": parsed.parent = value
            default: parsed.cwd = value
            }
            index += 2
        }
        parsed.command = args[index...].joined(separator: " ")
        guard !parsed.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIError(message: helperUsage)
        }
        return parsed
    }

    /// Starts the helper's persistent workspace and records the launch.
    private func runHelperLaunch(_ args: [String], client: SocketClient, jsonOutput: Bool) throws {
        let parsed = try Self.parseHelperLaunchArguments(args)
        let env = ProcessInfo.processInfo.environment
        guard let parent = parsed.parent ?? env["CMUX_SURFACE_ID"].flatMap({ $0.isEmpty ? nil : $0 }) else {
            throw CLIError(message: "cmux helper launch: run it from an agent's surface or pass --parent <surface>")
        }
        let launchId = UUID().uuidString.lowercased()
        let name = parsed.name ?? "helper-\(launchId.prefix(8))"
        let wrapper = [
            Self.helperCLIExecutablePath(), "helper", "run",
            "--launch", launchId, "--parent", parent, "--name", name, "--", parsed.command,
        ].map(Self.helperShellQuote).joined(separator: " ")
        var params: [String: Any] = [
            "local_persistent_pty": true,
            "initial_command": "exec " + wrapper,
            "title": name,
            "focus": false,
        ]
        if let cwd = parsed.cwd { params["cwd"] = resolvePath(cwd) }
        let response = try client.sendV2(method: "workspace.create", params: params)
        let record = HelperLaunchRecord(
            launchId: launchId,
            name: name,
            parentSurfaceId: parent,
            parentWorkspaceId: parsed.parent == nil ? env["CMUX_WORKSPACE_ID"] : nil,
            parentSessionId: helperParentSessionId(parent: parent, client: client),
            helperWorkspaceId: response["workspace_id"] as? String,
            helperSurfaceId: response["surface_id"] as? String,
            command: parsed.command,
            createdAt: Date()
        )
        try Self.saveHelperLaunchRecord(record)
        if jsonOutput {
            print(String(decoding: try Self.helperRecordEncoder().encode(record), as: UTF8.self))
        } else {
            print("OK \(launchId) \(name) \(record.helperWorkspaceId ?? "?")")
        }
    }

    /// The parent's provider session from its resume record, when it has one.
    private func helperParentSessionId(parent: String, client: SocketClient) -> String? {
        guard let payload = try? client.sendV2(method: "surface.resume.get", params: ["surface_id": parent]),
              let binding = payload["resume_binding"] as? [String: Any] else { return nil }
        return binding["checkpoint_id"] as? String
    }

    /// Sends a report or help request from inside a helper to its parent.
    private func runHelperMessage(kind: String, words: [String], client: SocketClient, jsonOutput: Bool) throws {
        let env = ProcessInfo.processInfo.environment
        guard let launchId = env[Self.helperLaunchEnvironmentKey], !launchId.isEmpty,
              let parent = env[Self.helperParentEnvironmentKey], !parent.isEmpty,
              let name = env[Self.helperNameEnvironmentKey], !name.isEmpty else {
            throw CLIError(message: "cmux helper \(kind): only a helper started by cmux helper launch can send this")
        }
        var text = words.joined(separator: " ")
        if text == "-" {
            text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIError(message: Self.helperUsage)
        }
        let body = kind == "help"
            ? "Help requested by helper \(name): \(text)"
            : "Report from helper \(name): \(text)"
        try runAgentMessageSend(
            ["--from", name, "--thread", launchId, "--", parent, body],
            client: client,
            jsonOutput: jsonOutput
        )
    }

    /// Runs the helper's command as a child that owns the terminal, then
    /// sends its exit code to the parent and exits with the same code. It
    /// holds no socket while the command runs, so app restarts do not matter.
    private func runHelperWrapper(_ args: [String]) -> Never {
        var options: [String: String] = [:]
        var index = 0
        while index + 1 < args.count, args[index] != "--" {
            options[args[index]] = args[index + 1]
            index += 2
        }
        let command = index < args.count ? args[(index + 1)...].joined(separator: " ") : ""
        guard let launchId = options["--launch"], let parent = options["--parent"],
              let name = options["--name"], !command.isEmpty else {
            FileHandle.standardError.write(Data((Self.helperUsage + "\n").utf8))
            exit(2)
        }
        setenv(Self.helperLaunchEnvironmentKey, launchId, 1)
        setenv(Self.helperParentEnvironmentKey, parent, 1)
        setenv(Self.helperNameEnvironmentKey, name, 1)
        // Ctrl-C and Ctrl-\ belong to the command; the wrapper must live to report.
        signal(SIGINT, SIG_IGN)
        signal(SIGQUIT, SIG_IGN)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", command]
        let code: Int32
        do {
            try child.run()
            child.waitUntilExit()
            code = child.terminationReason == .uncaughtSignal
                ? 128 + child.terminationStatus : child.terminationStatus
        } catch {
            FileHandle.standardError.write(Data("cmux helper: could not start the command: \(error)\n".utf8))
            code = 127
        }
        Self.sendHelperExit(code: code, launchId: launchId, parent: parent, name: name)
        exit(code)
    }

    /// Sends the exit message through this same CLI (the normal socket and
    /// authentication path), retrying while the app does not answer.
    static func sendHelperExit(code: Int32, launchId: String, parent: String, name: String) {
        let body = "Helper \(name) exited with code \(code)."
        let arguments = ["agent", "message", "--from", name, "--thread", launchId, "--", parent, body]
        for attempt in 1...helperExitSendAttempts {
            let sender = Process()
            sender.executableURL = URL(fileURLWithPath: helperCLIExecutablePath())
            sender.arguments = arguments
            sender.standardOutput = FileHandle.nullDevice
            if (try? sender.run()) != nil {
                sender.waitUntilExit()
                if sender.terminationStatus == 0 { return }
            }
            if attempt < helperExitSendAttempts { Thread.sleep(forTimeInterval: helperExitSendInterval) }
        }
        FileHandle.standardError.write(Data("cmux helper: the exit code never reached \(parent)\n".utf8))
    }

    /// Prints the recorded launches, newest first.
    private func runHelperList(jsonOutput: Bool) throws {
        let records = Self.loadHelperLaunchRecords()
        if jsonOutput {
            let data = try Self.helperRecordEncoder().encode(records)
            print(String(decoding: data, as: UTF8.self))
            return
        }
        for record in records {
            print("\(record.launchId) \(record.name) parent=\(record.parentSurfaceId) "
                + "workspace=\(record.helperWorkspaceId ?? "?")")
        }
    }

    static func helperLaunchDirectory() -> URL {
        CmuxStateDirectory.url(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
            .appendingPathComponent("helper-launches", isDirectory: true)
    }

    static func helperRecordEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return encoder
    }

    /// Writes one record atomically, readable only by this user.
    static func saveHelperLaunchRecord(_ record: HelperLaunchRecord) throws {
        let directory = helperLaunchDirectory()
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        let file = directory.appendingPathComponent("\(record.launchId).json")
        try helperRecordEncoder().encode(record).write(to: file, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// Reads every record; unreadable files are skipped. O(R) for R records.
    static func loadHelperLaunchRecords() -> [HelperLaunchRecord] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(
            at: helperLaunchDirectory(), includingPropertiesForKeys: nil
        )) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(HelperLaunchRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// The absolute path of this CLI, which the wrapper and the exit sender run.
    static func helperCLIExecutablePath() -> String {
        if let bundled = ProcessInfo.processInfo.environment["CMUX_BUNDLED_CLI_PATH"], bundled.hasPrefix("/") {
            return bundled
        }
        return Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? CommandLine.arguments[0]
    }

    static func helperShellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
