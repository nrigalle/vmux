public import Foundation

/// Creates a named Codex session through Codex's own app server, so its id and rollout are known
/// before the terminal opens it with `codex resume <id>`.
///
/// Speaks the app server's line-delimited JSON-RPC over stdio: `initialize`, the `initialized`
/// notification, `thread/start`, then `thread/name/set`, which writes the rollout so the session
/// exists on disk. The server is ended right after. Claude Trace's contract: never invent an id.
public struct CodexThreadStarter: Sendable {
    /// What the new session starts with.
    public struct Options: Sendable, Hashable {
        /// Folder the session works in.
        public let workingDirectory: String
        /// Model id, nil for the account default.
        public let model: String?
        /// Reasoning effort, nil for the model's default.
        public let effort: String?
        /// Approvals and sandbox, the same the terminal passes when it opens the session.
        public let permissionMode: ClaudePermissionMode
        /// Name shown by `codex resume` and in the history.
        public let name: String

        /// Creates options.
        public init(workingDirectory: String, model: String?, effort: String?, permissionMode: ClaudePermissionMode, name: String) {
            self.workingDirectory = workingDirectory
            self.model = model
            self.effort = effort
            self.permissionMode = permissionMode
            self.name = name
        }
    }

    /// A session Codex created.
    public struct Thread: Sendable, Hashable {
        /// Session id, what `codex resume` takes.
        public let id: String
        /// The rollout file, when the server reports it.
        public let rolloutPath: String?
    }

    /// Why a session could not be created; the app words each case for the person.
    public enum Failure: Error, Sendable, Hashable {
        /// The `codex` process did not start; the system's explanation.
        case launchFailed(String)
        /// Codex answered with an error; its message, as Codex wrote it.
        case refused(String)
        /// Codex answered without a usable session id.
        case invalidSession
        /// Codex exited before the session was saved.
        case closed
        /// Codex did not finish within ``CodexThreadStarter/timeout``.
        case timedOut
    }

    /// Longest wait for the whole exchange.
    public static let timeout: Duration = .seconds(15)
    /// Largest response line accepted from the server.
    private static let maxLineBytes = 1 << 20

    private let executable: URL
    private let environment: [String: String]

    /// Creates a starter.
    /// - Parameters:
    ///   - executable: The `codex` binary.
    ///   - environment: Environment of the app server, the person's login-shell environment.
    public init(executable: URL, environment: [String: String]) {
        self.executable = executable
        self.environment = environment
    }

    /// Creates the session.
    /// - Throws: ``Failure`` when the server cannot start, refuses, times out, or returns no valid id.
    public func start(_ options: Options) async throws -> Thread {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["app-server", "--listen", "stdio://"]
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: options.workingDirectory, isDirectory: true)
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw Failure.launchFailed(error.localizedDescription)
        }
        defer {
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }
        return try await withThrowingTaskGroup(of: Thread.self) { group in
            group.addTask {
                try await Self.exchange(options, input: input.fileHandleForWriting, output: output.fileHandleForReading)
            }
            group.addTask {
                try await Task.sleep(for: Self.timeout)
                throw Failure.timedOut
            }
            defer { group.cancelAll() }
            guard let thread = try await group.next() else {
                throw Failure.closed
            }
            return thread
        }
    }

    /// Runs the request sequence and returns the thread once its name is saved.
    private static func exchange(_ options: Options, input: FileHandle, output: FileHandle) async throws -> Thread {
        try send(["method": "initialize", "id": 1, "params": ["clientInfo": ["name": "cmux_trace", "title": "cmux Trace", "version": "1"]]], to: input)
        var created: Thread?
        for try await line in output.bytes.lines {
            guard line.utf8.count <= maxLineBytes,
                  let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let id = message["id"] as? Int else { continue }
            if let error = message["error"] as? [String: Any] {
                throw Failure.refused(error["message"] as? String ?? "")
            }
            switch id {
            case 1:
                try send(["method": "initialized", "params": [String: Any]()], to: input)
                try send(["method": "thread/start", "id": 2, "params": threadParameters(options)], to: input)
            case 2:
                guard let thread = (message["result"] as? [String: Any])?["thread"] as? [String: Any],
                      let id = thread["id"] as? String, id == thread["sessionId"] as? String,
                      UUID(uuidString: id) != nil else {
                    throw Failure.invalidSession
                }
                created = Thread(id: id, rolloutPath: (thread["path"] as? String).flatMap { $0.isEmpty ? nil : $0 })
                try send(["method": "thread/name/set", "id": 3, "params": ["threadId": id, "name": options.name]], to: input)
            case 3:
                guard let created else { throw Failure.invalidSession }
                return created
            default:
                continue
            }
        }
        throw Failure.closed
    }

    private static func threadParameters(_ options: Options) -> [String: Any] {
        var parameters: [String: Any] = ["cwd": options.workingDirectory, "serviceName": "cmux_trace"]
        if let policy = options.permissionMode.codexThreadPolicy {
            parameters["approvalPolicy"] = policy.approvalPolicy
            parameters["sandbox"] = policy.sandbox
        }
        if let model = options.model { parameters["model"] = model }
        if let effort = options.effort { parameters["config"] = ["model_reasoning_effort": effort] }
        return parameters
    }

    private static func send(_ message: [String: Any], to input: FileHandle) throws {
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0x0A)
        try input.write(contentsOf: data)
    }
}
