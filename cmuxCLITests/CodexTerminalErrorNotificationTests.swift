import Darwin
import Foundation
import Testing

private final class CodexTerminalErrorBundleMarker: NSObject {}

@Suite("Codex terminal error notifications", .serialized)
struct CodexTerminalErrorNotificationTests {
    @Test("A persisted terminal error wins over partial assistant output")
    func nestedTurnCompleteErrorNotifies() throws {
        let root = URL(
            fileURLWithPath: "/tmp/cmux-cterr-\(UUID().uuidString.prefix(8))",
            isDirectory: true
        )
        let socketPath = root.appendingPathComponent("c.sock").path
        let transcriptURL = root.appendingPathComponent("rollout.jsonl")
        let workspaceID = "11111111-1111-1111-1111-111111111111"
        let surfaceID = "22222222-2222-2222-2222-222222222222"
        let sessionID = "codex-session-terminal-error"
        let turnID = "turn-terminal-error"

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try """
        {"timestamp":"2026-07-15T07:55:29.462Z","type":"session_meta","payload":{"id":"\(sessionID)","cwd":"\(root.path)"}}
        {"timestamp":"2026-07-15T07:55:29.500Z","type":"event_msg","payload":{"type":"task_started","turn_id":"\(turnID)","started_at":1784102129}}
        {"timestamp":"2026-07-15T07:55:29.600Z","type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Partial response"}]}}
        {"timestamp":"2026-07-15T07:55:29.804Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"\(turnID)","last_agent_message":"Partial response","error":{"message":"Selected model is at capacity. Please try a different model.","codex_error_info":"server_overloaded"}}}
        """.write(to: transcriptURL, atomically: true, encoding: .utf8)

        let server = try CodexTerminalErrorSocketServer(
            socketPath: socketPath,
            surfaceID: surfaceID
        )
        server.start()
        defer { server.stop() }

        var environment = ProcessInfo.processInfo.environment
        environment["CMUX_SOCKET_PATH"] = socketPath
        environment["CMUX_WORKSPACE_ID"] = workspaceID
        environment["CMUX_SURFACE_ID"] = surfaceID
        environment["CMUX_AGENT_HOOK_STATE_DIR"] = root.path
        environment["CMUX_CLI_SENTRY_DISABLED"] = "1"
        // Keep this foreground error fixture independent of other Codex test
        // processes in the app-host ancestry walk.
        environment["CMUX_CODEX_HOOK_PID"] = "2"

        let hookInput = """
        {"session_id":"\(sessionID)","turn_id":"\(turnID)","transcript_path":"\(transcriptURL.path)","cwd":"\(root.path)","hook_event_name":"Stop","model":"gpt-5.5","permission_mode":"default","stop_hook_active":false,"last_assistant_message":"Partial response"}
        """
        let cliPath = try BundledCLITestSupport.bundledCLIPath(
            for: CodexTerminalErrorBundleMarker.self
        )
        let result = CodexTerminalErrorProcess().run(
            executablePath: cliPath,
            arguments: ["hooks", "codex", "stop"],
            environment: environment,
            standardInput: hookInput,
            timeout: 5
        )

        #expect(!result.timedOut, "\(result.stderr)")
        #expect(result.status == 0, "\(result.stderr)")
        #expect(
            AgentJournalAppendCapture.captures(in: server.commands).contains { capture in
                guard capture.kind == "agent.error.reported",
                      capture.workspaceId == workspaceID,
                      capture.surfaceId == surfaceID,
                      let attention = capture.draft["attention"] as? [String: Any],
                      let notification = attention["notification"] as? [String: Any] else {
                    return false
                }
                return notification["title"] as? String == "Codex" &&
                    notification["subtitle"] as? String == "Error" &&
                    notification["body"] as? String == "Selected model is at capacity. Please try a different model."
            },
            "Expected the nested terminal error to notify, saw \(server.commands)"
        )
        #expect(
            server.commands.contains { command in
                command.contains("set_status codex Codex error") &&
                    command.contains("--icon=exclamationmark.triangle.fill") &&
                    command.contains("--color=#FF453A") &&
                    command.contains("--priority=100")
            },
            "Expected the nested terminal error to set error status, saw \(server.commands)"
        )
    }

    // The Tower CEO turn of 12 Oct 2026 15:52:15Z, copied from its Codex rollout: a turn the
    // CEO ended on purpose with an empty final answer, which raised a false "Codex ended
    // before sending a final response" alert. Opaque reasoning blobs and the CTO's report text
    // are redacted in the fixture; every field the hooks read is as Codex wrote it.
    private static let towerTurnID = "01a130d0-89ac-7492-bc64-7d30d8f186ac"
    private static let towerSessionID = "01a12f40-164a-7810-aa18-aea4a629041e"

    /// The fixture's rollout lines, read from the repository.
    private static func towerTurnLines() throws -> [String] {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("tests/fixtures/codex-empty-final-answer/tower-ceo-turn-2026-10-12T155215Z.jsonl")
        return try String(contentsOf: fixture, encoding: .utf8)
            .split(separator: "\n").map(String.init)
    }

    /// Whether a rollout line is one of the turn's final-answer records.
    private static func isFinalAnswerRecord(_ line: String) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let payload = object["payload"] as? [String: Any] else { return false }
        let item = payload["item"] as? [String: Any]
        return payload["phase"] as? String == "final_answer" || item?["phase"] as? String == "final_answer"
    }

    /// Runs the real `cmux hooks codex stop` on `transcript` against the fixture socket and
    /// returns what the CLI sent, with the notifications production reconciliation admitted.
    private static func runTowerStop(transcript: [String]) throws -> [String] {
        let root = URL(fileURLWithPath: "/tmp/cmux-cterr-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let socketPath = root.appendingPathComponent("c.sock").path
        let transcriptURL = root.appendingPathComponent("rollout.jsonl")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try (transcript.joined(separator: "\n") + "\n").write(to: transcriptURL, atomically: true, encoding: .utf8)

        let surfaceID = "22222222-2222-2222-2222-222222222222"
        let server = try CodexTerminalErrorSocketServer(socketPath: socketPath, surfaceID: surfaceID)
        server.start()
        defer { server.stop() }

        var environment = ProcessInfo.processInfo.environment
        environment["CMUX_SOCKET_PATH"] = socketPath
        environment["CMUX_WORKSPACE_ID"] = "11111111-1111-1111-1111-111111111111"
        environment["CMUX_SURFACE_ID"] = surfaceID
        environment["CMUX_AGENT_HOOK_STATE_DIR"] = root.path
        environment["CMUX_CLI_SENTRY_DISABLED"] = "1"
        environment["CMUX_CODEX_HOOK_PID"] = "2"
        let hookInput = """
        {"session_id":"\(towerSessionID)","turn_id":"\(towerTurnID)","transcript_path":"\(transcriptURL.path)","cwd":"\(root.path)","hook_event_name":"Stop","model":"gpt-6-astra","permission_mode":"bypassPermissions","stop_hook_active":false,"last_assistant_message":null}
        """
        let result = CodexTerminalErrorProcess().run(
            executablePath: try BundledCLITestSupport.bundledCLIPath(for: CodexTerminalErrorBundleMarker.self),
            arguments: ["hooks", "codex", "stop"],
            environment: environment,
            standardInput: hookInput,
            timeout: 5
        )
        #expect(!result.timedOut, "\(result.stderr)")
        #expect(result.status == 0, "\(result.stderr)")
        return server.commands
    }

    @Test("A deliberate empty final answer ends the turn normally")
    func emptyFinalAnswerIsNormalEnd() throws {
        let commands = try Self.runTowerStop(transcript: Self.towerTurnLines())
        let captures = AgentJournalAppendCapture.captures(in: commands)
        #expect(captures.contains { $0.kind == "agent.turn.completed" && $0.sessionId == Self.towerSessionID },
                "Expected a completed turn, saw \(commands)")
        #expect(!captures.contains { $0.kind == "agent.error.reported" }, "Expected no error row, saw \(commands)")
        #expect(!commands.contains { $0.contains("Codex ended before sending a final response") || $0.contains("--color=#FF453A") },
                "Expected no error alert or error status, saw \(commands)")
        #expect(commands.contains { $0.contains("set_status codex Idle") }, "Expected the idle status, saw \(commands)")
    }

    @Test("The same turn with a terminal error still alerts")
    func emptyFinalAnswerWithTerminalErrorAlerts() throws {
        var lines = try Self.towerTurnLines()
        var terminal = try #require(try JSONSerialization.jsonObject(with: Data(lines[lines.count - 1].utf8)) as? [String: Any])
        var payload = try #require(terminal["payload"] as? [String: Any])
        #expect(payload["type"] as? String == "task_complete")
        payload["error"] = ["message": "Selected model is at capacity. Please try a different model.", "codex_error_info": "server_overloaded"]
        terminal["payload"] = payload
        lines[lines.count - 1] = String(decoding: try JSONSerialization.data(withJSONObject: terminal), as: UTF8.self)

        let commands = try Self.runTowerStop(transcript: lines)
        #expect(Self.errorAlertRows(in: commands) == 1, "Expected one error alert row, saw \(commands)")
        #expect(commands.filter { $0.hasPrefix("notify_target_async") && $0.contains("Codex|Error|Selected model is at capacity") }.count == 1,
                "Expected one error notification, saw \(commands)")
        #expect(commands.contains { $0.contains("set_status codex Codex error") && $0.contains("--color=#FF453A") },
                "Expected the error status, saw \(commands)")
    }

    @Test("The same turn without any final item still alerts")
    func turnWithoutFinalItemAlerts() throws {
        let commands = try Self.runTowerStop(transcript: Self.towerTurnLines().filter { !Self.isFinalAnswerRecord($0) })
        #expect(Self.errorAlertRows(in: commands) == 1, "Expected one error alert row, saw \(commands)")
        #expect(commands.contains { $0.hasPrefix("notify_target_async") && $0.contains("Codex|Error|Codex ended before sending a final response") },
                "Expected the no-final-response notification, saw \(commands)")
    }

    /// How many error journal rows carry an alert. A failed stop writes two error rows: the
    /// turn boundary (no notification) and the alert itself (`attention.notification`); only
    /// the second one alerts, so it is the one that must appear exactly once.
    private static func errorAlertRows(in commands: [String]) -> Int {
        AgentJournalAppendCapture.captures(in: commands).filter { capture in
            capture.kind == "agent.error.reported"
                && (capture.draft["attention"] as? [String: Any])?["notification"] != nil
        }.count
    }
}

private final class CodexTerminalErrorSocketServer: @unchecked Sendable {
    private let listenerFD: Int32
    private let surfaceID: String
    private let lock = NSLock()
    private var recordedCommands: [String] = []
    private let notifications = AgentHookTestNotificationPipeline()
    private let finished = DispatchSemaphore(value: 0)

    var commands: [String] {
        lock.withLock { recordedCommands }
    }

    init(socketPath: String, surfaceID: String) throws {
        unlink(socketPath)
        let listenerFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenerFD >= 0 else { throw Self.posixError("socket") }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let maxPathLength = MemoryLayout.size(ofValue: address.sun_path)
        guard socketPath.utf8.count < maxPathLength else {
            Darwin.close(listenerFD)
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(ENAMETOOLONG),
                userInfo: [NSLocalizedDescriptionKey: "Socket path exceeds sockaddr_un.sun_path: \(socketPath)"]
            )
        }
        socketPath.withCString { source in
            withUnsafeMutablePointer(to: &address.sun_path) { destination in
                strncpy(
                    UnsafeMutableRawPointer(destination).assumingMemoryBound(to: CChar.self),
                    source,
                    maxPathLength - 1
                )
            }
        }
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listenerFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0, Darwin.listen(listenerFD, 1) == 0 else {
            Darwin.close(listenerFD)
            throw Self.posixError("bind/listen")
        }
        self.listenerFD = listenerFD
        self.surfaceID = surfaceID
    }

    func start() {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            defer { finished.signal() }
            var address = sockaddr_un()
            var addressLength = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listenerFD, $0, &addressLength)
                }
            }
            guard clientFD >= 0 else { return }
            defer { Darwin.close(clientFD) }
            guard ignoreSIGPIPE(onAcceptedFixtureSocket: clientFD) else { return }

            var pending = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = Darwin.read(clientFD, &buffer, buffer.count)
                if count < 0 {
                    if errno == EINTR { continue }
                    return
                }
                if count == 0 { return }
                pending.append(buffer, count: count)

                while let newline = pending.firstRange(of: Data([0x0A])) {
                    let lineData = pending.subdata(in: 0..<newline.lowerBound)
                    pending.removeSubrange(0...newline.lowerBound)
                    guard let line = String(data: lineData, encoding: .utf8) else { continue }
                    lock.withLock {
                        // The CLI submits semantic journal events. Record only
                        // effects admitted by production reconciliation, so this
                        // assertion still proves delivery of the terminal error.
                        recordedCommands.append(contentsOf: [line] + notifications.effects(for: line))
                    }
                    let response = response(for: line) + "\n"
                    guard Self.writeAll(response, to: clientFD) else { return }
                }
            }
        }
    }

    func stop() {
        Darwin.shutdown(listenerFD, SHUT_RDWR)
        Darwin.close(listenerFD)
        _ = finished.wait(timeout: .now() + 1)
    }

    private func response(for line: String) -> String {
        guard let data = line.data(using: .utf8),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = payload["id"] as? String else {
            return "OK"
        }
        let method = payload["method"] as? String
        let result: [String: Any]
        switch method {
        case "agent.resolve_delivery_target":
            result = ["source": "surface", "workspace_id": "11111111-1111-1111-1111-111111111111", "surface_id": surfaceID]
        case "agent.hook.barrier":
            result = [:]
        case "surface.list":
            result = ["surfaces": [["id": surfaceID, "ref": surfaceID, "focused": true]]]
        default:
            result = [:]
        }
        let response: [String: Any] = ["id": id, "ok": true, "result": result]
        let responseData = try? JSONSerialization.data(withJSONObject: response)
        return String(data: responseData ?? Data("{}".utf8), encoding: .utf8) ?? "{}"
    }

    private static func writeAll(_ string: String, to fd: Int32) -> Bool {
        let bytes = Array(string.utf8)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { buffer in
                Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), bytes.count - offset)
            }
            if written > 0 {
                offset += written
            } else if written < 0, errno == EINTR {
                continue
            } else {
                return false
            }
        }
        return true
    }

    private static func posixError(_ operation: String) -> NSError {
        NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(errno),
            userInfo: [NSLocalizedDescriptionKey: "\(operation) failed: \(String(cString: strerror(errno)))"]
        )
    }
}

private struct CodexTerminalErrorProcess {
    struct Result {
        let status: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
    }

    func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String],
        standardInput: String,
        timeout: TimeInterval
    ) -> Result {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        let stdin = Pipe()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            return Result(status: -1, stdout: "", stderr: String(describing: error), timedOut: false)
        }
        stdin.fileHandleForWriting.write(Data(standardInput.utf8))
        try? stdin.fileHandleForWriting.close()

        let timedOut = waitForProcessExit(process, timeout: timeout) == .timedOut
        if timedOut {
            process.terminate()
            if waitForProcessExit(process, timeout: 1) == .timedOut {
                Darwin.kill(process.processIdentifier, SIGKILL)
                guard waitForProcessExit(process, timeout: 1) == .success else {
                    return Result(
                        status: -1,
                        stdout: "",
                        stderr: "Process did not terminate after timeout",
                        timedOut: true
                    )
                }
            }
        }
        return Result(
            status: process.terminationStatus,
            stdout: String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
            stderr: String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
            timedOut: timedOut
        )
    }
}
