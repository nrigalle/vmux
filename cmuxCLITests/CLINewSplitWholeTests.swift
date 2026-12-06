import Darwin
import Foundation
import Testing

/// `cmux new-split --whole right|down|left|up` asks the app for a column or
/// row beside the whole workspace (`surface.split` with `whole: true`, item 32).
@Suite(.serialized)
struct CLINewSplitWholeTests {
    private static let callerWorkspaceID = "11111111-1111-1111-1111-111111111111"
    private static let callerSurfaceID = "22222222-2222-2222-2222-222222222222"
    private static let timeout: TimeInterval = 60
    private static let noRoomForColumn = "Not enough room for a column. Widen the window or close a pane."

    @Test(arguments: ["right", "down", "left", "up"])
    func wholeSendsTheDirectionWithTheWholeFlag(direction: String) throws {
        let run = try runCLI(arguments: ["new-split", "--whole", direction])

        #expect(run.result.status == 0, Comment(rawValue: run.result.stderr + run.result.stdout))
        let split = try #require(run.requests.last { $0["method"] as? String == "surface.split" })
        let params = try #require(split["params"] as? [String: Any])
        #expect(params["direction"] as? String == direction)
        #expect(params["whole"] as? Bool == true)
        // The CLI keeps its focus policy: no focus unless asked.
        #expect(params["focus"] as? Bool == false)
    }

    @Test func wholeAcceptsTheEqualsForm() throws {
        let run = try runCLI(arguments: ["new-split", "--whole=down"])

        #expect(run.result.status == 0, Comment(rawValue: run.result.stderr + run.result.stdout))
        let params = try #require(run.requests.last?["params"] as? [String: Any])
        #expect(params["direction"] as? String == "down")
        #expect(params["whole"] as? Bool == true)
    }

    @Test func aPlainSplitDoesNotAskForAWholeSplit() throws {
        let run = try runCLI(arguments: ["new-split", "right"])

        #expect(run.result.status == 0, Comment(rawValue: run.result.stderr + run.result.stdout))
        let params = try #require(run.requests.last?["params"] as? [String: Any])
        #expect(params["direction"] as? String == "right")
        #expect(params["whole"] == nil)
    }

    @Test func wrongWholeArgumentsFailWithoutSplitting() throws {
        for arguments in [
            ["new-split", "--whole", "sideways"],
            ["new-split", "--whole", "right", "down"],
            ["new-split", "--whole"],
        ] {
            let run = try runCLI(arguments: arguments)

            #expect(run.result.status != 0, Comment(rawValue: arguments.joined(separator: " ")))
            #expect(
                run.requests.contains { $0["method"] as? String == "surface.split" } == false,
                Comment(rawValue: arguments.joined(separator: " "))
            )
        }
    }

    @Test func aRefusedColumnPrintsTheReasonAndFails() throws {
        let run = try runCLI(
            arguments: ["new-split", "--whole", "right"],
            splitError: ["code": "no_space", "message": Self.noRoomForColumn]
        )

        #expect(run.result.status != 0)
        #expect(run.result.stderr.contains(Self.noRoomForColumn), Comment(rawValue: run.result.stderr))
    }

    @Test func helpDescribesWhole() throws {
        let run = try runCLI(arguments: ["new-split", "--help"])

        #expect(run.result.status == 0, Comment(rawValue: run.result.stderr))
        #expect(run.result.stdout.contains("--whole <left|right|up|down>"), Comment(rawValue: run.result.stdout))
    }

    // MARK: - Harness

    private struct Run {
        let result: CLIHookProcessRunner.Result
        let requests: [[String: Any]]
    }

    /// Runs the bundled CLI against a mock socket that answers every request
    /// with success, or `surface.split` with `splitError` when given.
    private func runCLI(arguments: [String], splitError: [String: String]? = nil) throws -> Run {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-cli-new-split-\(UUID().uuidString)", isDirectory: true)
        let home = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let socketPath = makeCodexHookSocketPath("newsplit")
        let listenerFD = try bindCodexHookUnixSocket(at: socketPath)
        let recorder = RequestRecorder()
        let server = Self.startMockServer(listenerFD: listenerFD, recorder: recorder, splitError: splitError)
        defer {
            server.stop.set()
            _ = server.done.wait(timeout: .now() + 5)
            Darwin.close(listenerFD)
            unlink(socketPath)
        }

        let result = CLIHookProcessRunner.run(
            executablePath: try BundledCLITestSupport.bundledCLIPath(for: CLITestBundleAnchor.self),
            arguments: arguments,
            environment: [
                "CMUX_SOCKET_PATH": socketPath,
                "CMUX_SOCKET_PASSWORD": "",
                "CMUX_WORKSPACE_ID": Self.callerWorkspaceID,
                "CMUX_SURFACE_ID": Self.callerSurfaceID,
                "CMUX_CLI_SENTRY_DISABLED": "1",
                "CFFIXED_USER_HOME": home.path,
                "HOME": home.path,
                "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin",
            ],
            timeout: Self.timeout
        )
        #expect(!result.timedOut, Comment(rawValue: result.stderr))
        return Run(result: result, requests: recorder.requests())
    }

    private final class RequestRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []

        func record(_ line: String) {
            lock.lock()
            lines.append(line)
            lock.unlock()
        }

        func requests() -> [[String: Any]] {
            lock.lock()
            let snapshot = lines
            lock.unlock()
            return snapshot.compactMap(codexHookJSONObject)
        }
    }

    private final class StopFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false

        var isSet: Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func set() {
            lock.lock()
            value = true
            lock.unlock()
        }
    }

    /// Accepts clients until `stop` is set, polling so the loop ends when the test does.
    private static func startMockServer(
        listenerFD: Int32,
        recorder: RequestRecorder,
        splitError: [String: String]?
    ) -> (done: DispatchSemaphore, stop: StopFlag) {
        let done = DispatchSemaphore(value: 0)
        let stop = StopFlag()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { done.signal() }
            while !stop.isSet {
                var pollFD = pollfd(fd: listenerFD, events: Int16(POLLIN), revents: 0)
                let ready = Darwin.poll(&pollFD, 1, 100)
                if ready < 0 {
                    if errno == EINTR { continue }
                    return
                }
                guard ready > 0 else { continue }
                let clientFD = Darwin.accept(listenerFD, nil, nil)
                if clientFD < 0 {
                    if errno == EINTR { continue }
                    return
                }
                serve(clientFD: clientFD, recorder: recorder, splitError: splitError)
            }
        }
        return (done, stop)
    }

    private static func serve(clientFD: Int32, recorder: RequestRecorder, splitError: [String: String]?) {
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
                recorder.record(line)
                let request = codexHookJSONObject(line)
                let id = (request?["id"] as? String) ?? "unknown"
                let response: String
                if let splitError, request?["method"] as? String == "surface.split" {
                    let payload: [String: Any] = ["id": id, "ok": false, "error": splitError]
                    let data = (try? JSONSerialization.data(withJSONObject: payload, options: [])) ?? Data("{}".utf8)
                    response = String(data: data, encoding: .utf8) ?? "{}"
                } else {
                    response = codexHookV2Response(
                        id: id,
                        ok: true,
                        result: [
                            "workspace_id": callerWorkspaceID,
                            "surface_id": "33333333-3333-3333-3333-333333333333",
                            "pane_id": "44444444-4444-4444-4444-444444444444",
                            "type": "terminal",
                        ]
                    )
                }
                guard writeAllToFixtureSocket(response + "\n", fd: clientFD) else { return }
            }
        }
    }
}
