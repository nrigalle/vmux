import CMUXAgentLaunch
import Darwin
import Foundation
import OSLog

nonisolated private let agentHookDeliveryProcessLogger = Logger(
    subsystem: "com.cmuxterm.app",
    category: "AgentHookDelivery"
)

/// Runs one admitted hook through the bundled CLI with a cancellable deadline.
struct AgentHookDeliveryProcess: Sendable {
    private enum Completion: Sendable {
        case exited(Int32)
        case deadline
        case cancelled
        case inputFailure(String)
        case launchFailure(String)
    }

    private let executableURLProvider: @Sendable () -> URL?
    private let processTimeout: Duration
    private let deliveryTimeout: Duration
    private let terminationGrace: Duration
    private let socketCapabilityProvider: (@Sendable () -> String?)?

    init(
        executableURLProvider: @escaping @Sendable () -> URL? = {
            Bundle.main.resourceURL?.appendingPathComponent("bin/cmux", isDirectory: false)
        },
        processTimeout: Duration = .seconds(15),
        deliveryTimeout: Duration = .seconds(16),
        terminationGrace: Duration = .milliseconds(250),
        socketCapabilityProvider: (@Sendable () -> String?)? = nil
    ) {
        self.executableURLProvider = executableURLProvider
        self.processTimeout = processTimeout
        self.deliveryTimeout = deliveryTimeout
        self.terminationGrace = terminationGrace
        self.socketCapabilityProvider = socketCapabilityProvider
    }

    func deliver(_ event: AgentHookDeliveryEvent) async {
        guard let executableURL = executableURLProvider(),
              FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            agentHookDeliveryProcessLogger.error("Bundled hook-delivery CLI is unavailable")
            return
        }

        // Lifecycle/status mutations are idempotent or notification-deduped, so
        // retry one infrastructure/process failure. High-volume tool telemetry
        // remains single-attempt best effort and cannot multiply its load.
        let maximumAttempts = event.isBestEffortTelemetry ? 1 : 2
        let clock = ContinuousClock()
        // The complete retry sequence stays below the app's 18-second lane
        // barrier. The deadline begins at queue admission so same-lane backlog
        // consumes one shared window instead of multiplying this timeout.
        let deliveryDeadline = (
            event.queueAdmissionInstant ?? clock.now
        ).advanced(by: deliveryTimeout)
        for attempt in 1...maximumAttempts {
            let remainingDeliveryTime = clock.now.duration(to: deliveryDeadline)
            guard remainingDeliveryTime > terminationGrace else {
                logFailure(.deadline)
                return
            }
            let completion = await runDeliveryAttempt(
                event,
                executableURL: executableURL,
                processTimeout: min(
                    processTimeout,
                    remainingDeliveryTime - terminationGrace
                )
            )
            switch completion {
            case .exited(0):
                return
            case .cancelled:
                return
            default:
                if attempt < maximumAttempts {
                    continue
                }
                logFailure(completion)
                return
            }
        }
    }

    private func runDeliveryAttempt(
        _ event: AgentHookDeliveryEvent,
        executableURL: URL,
        processTimeout: Duration
    ) async -> Completion {
        let input: FileHandle
        do {
            input = try Self.makeAnonymousInputFile(payload: Data(event.payload.utf8))
        } catch {
            return .inputFailure(error.localizedDescription)
        }
        defer { try? input.close() }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["--socket", event.socketPath] + event.deliveryArguments
        process.environment = deliveryEnvironment(event: event, executableURL: executableURL)
        if !event.relayBacked,
           let workingDirectory = event.environment["PWD"],
           FileManager.default.fileExists(atPath: workingDirectory) {
            process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)
        }
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let terminations = AsyncStream<Int32>(bufferingPolicy: .bufferingNewest(1)) { continuation in
            process.terminationHandler = { terminatedProcess in
                continuation.yield(terminatedProcess.terminationStatus)
                continuation.finish()
            }
        }
        do {
            try process.run()
            let processID = process.processIdentifier
            // The CLI repeats this in its first instructions. This parent-side
            // attempt closes the spawn window before the child reaches main().
            _ = Darwin.setpgid(processID, processID)
            let processGroupID = Self.processGroupIdentifier(
                processID: processID
            )

            let completion = await awaitCompletion(
                terminations: terminations,
                processTimeout: processTimeout
            )
            switch completion {
            case .cancelled:
                Self.terminateProcessGroup(
                    processID: processID,
                    processGroupID: processGroupID,
                    signal: SIGKILL
                )
            case .deadline:
                Self.terminateProcessGroup(
                    processID: processID,
                    processGroupID: processGroupID,
                    signal: SIGTERM
                )
                // Once escalation starts it must finish even if SIGTERM exits
                // the group leader or cancellation interrupts the grace wait.
                try? await ContinuousClock().sleep(for: terminationGrace)
                Self.terminateProcessGroup(
                    processID: processID,
                    processGroupID: processGroupID,
                    signal: SIGKILL
                )
            case .exited, .inputFailure, .launchFailure:
                break
            }
            process.terminationHandler = nil
            return completion
        } catch {
            process.terminationHandler = nil
            return .launchFailure(error.localizedDescription)
        }
    }

    private func logFailure(_ completion: Completion) {
        switch completion {
        case .exited(0), .cancelled:
            return
        case .exited(let status):
            agentHookDeliveryProcessLogger.error("Hook delivery exited with status \(status)")
        case .deadline:
            agentHookDeliveryProcessLogger.error("Hook delivery exceeded its process deadline")
        case .inputFailure(let message):
            agentHookDeliveryProcessLogger.error(
                "Could not stage hook input: \(message, privacy: .private)"
            )
        case .launchFailure(let message):
            agentHookDeliveryProcessLogger.error(
                "Could not launch hook delivery: \(message, privacy: .private)"
            )
        }
    }

    /// Builds the delivery CLI's environment from the app's own environment
    /// and the admitted event. The shared builder also forwards the app's
    /// isolation overrides (dead-letter file, hook state) so a tagged app's
    /// replayed hooks never write the user's real `~/.cmuxterm`.
    func deliveryEnvironment(
        event: AgentHookDeliveryEvent,
        executableURL: URL
    ) -> [String: String] {
        // This child is app-owned, so issue a fresh capability from the app's
        // authority instead of persisting the hook process's bearer in the
        // spool or event payload. Relay events describe a remote host and
        // never receive a local capability.
        var socketAuthentication: [String: String] = [:]
        if !event.relayBacked,
           let socketCapability = socketCapabilityProvider?(),
           !socketCapability.isEmpty {
            socketAuthentication["CMUX_SOCKET_CAPABILITY"] = socketCapability
        }
        var environment = AgentHookDeliveryEnvironment().environment(
            ambient: ProcessInfo.processInfo.environment,
            event: event.environment,
            relayBacked: event.relayBacked,
            socketPath: event.socketPath,
            executablePath: executableURL.path,
            bundleIdentifier: Bundle.main.bundleIdentifier,
            socketAuthentication: socketAuthentication
        )
        if environment[AgentHookDeliveryEnvironment.admissionTimestampKey] == nil,
           let timestamp = event.queueAdmissionTimestampMs {
            environment[AgentHookDeliveryEnvironment.admissionTimestampKey] = String(timestamp)
        }
        return environment
    }

    private func awaitCompletion(
        terminations: AsyncStream<Int32>,
        processTimeout: Duration
    ) async -> Completion {
        await withTaskGroup(of: Completion.self) { group in
            group.addTask {
                for await status in terminations {
                    return .exited(status)
                }
                return .cancelled
            }
            group.addTask {
                do {
                    // This is the child lifetime deadline, not polling or settling.
                    try await ContinuousClock().sleep(for: processTimeout)
                } catch {
                    return .cancelled
                }
                return .deadline
            }
            let completion = await group.next() ?? .cancelled
            group.cancelAll()
            return completion
        }
    }

    private static func processGroupIdentifier(processID: pid_t) -> pid_t? {
        Darwin.getpgid(processID) == processID ? processID : nil
    }

    private static func terminateProcessGroup(
        processID: pid_t,
        processGroupID: pid_t?,
        signal: Int32
    ) {
        if let processGroupID {
            _ = Darwin.kill(-processGroupID, signal)
        } else {
            _ = Darwin.kill(processID, signal)
        }
    }

    private static func makeAnonymousInputFile(payload: Data) throws -> FileHandle {
        var template = Array("\(NSTemporaryDirectory())cmux-agent-hook.XXXXXX".utf8CString)
        let descriptor = template.withUnsafeMutableBufferPointer { buffer -> Int32 in
            guard let baseAddress = buffer.baseAddress else { return -1 }
            return Darwin.mkstemp(baseAddress)
        }
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let path = template.withUnsafeBufferPointer { buffer in
            String(cString: buffer.baseAddress!)
        }
        _ = Darwin.unlink(path)
        _ = Darwin.fchmod(descriptor, S_IRUSR | S_IWUSR)

        do {
            try payload.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    guard let baseAddress = bytes.baseAddress else { break }
                    let written = Darwin.write(
                        descriptor,
                        baseAddress.advanced(by: offset),
                        bytes.count - offset
                    )
                    if written > 0 {
                        offset += written
                    } else if written < 0, errno == EINTR {
                        continue
                    } else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                }
            }
            guard Darwin.lseek(descriptor, 0, SEEK_SET) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        } catch {
            Darwin.close(descriptor)
            throw error
        }
    }
}
