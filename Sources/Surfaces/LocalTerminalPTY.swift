import Foundation
import OSLog

/// One local background terminal per durable surface, scoped to this app profile.
enum LocalTerminalPTY {
    private static let logger = Logger(subsystem: "com.cmuxterm.app", category: "local-pty")

    static func attachmentCommand(slot: UUID, initialCommand: String? = nil, existing: Bool) -> String? {
        guard let (executable, stateDirectory) = configuration else { return nil }
        var argv = [executable.path, "local-pty", "attach"] + arguments(slot: slot, directory: stateDirectory)
        if existing {
            argv.append("--existing")
        } else if let initialCommand {
            argv += ["--command", initialCommand]
        }
        return argv.map(quote).joined(separator: " ")
    }

    @discardableResult
    static func close(slot: UUID, waitForExit: Bool = false) -> Bool {
        guard let (executable, stateDirectory) = configuration else {
            logger.error("Could not close the local terminal because its daemon executable is missing")
            return false
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["local-pty", "close"] + arguments(slot: slot, directory: stateDirectory)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let completion = waitForExit ? DispatchSemaphore(value: 0) : nil
        process.terminationHandler = { process in
            if process.terminationStatus != 0 {
                logger.error("Local terminal close exited with status \(process.terminationStatus, privacy: .public)")
            }
            completion?.signal()
        }
        do {
            try process.run()
        } catch {
            logger.error("Could not start the local terminal close command: \(error.localizedDescription, privacy: .private)")
            return false
        }
        guard let completion else { return true }
        // A nested main run loop could deliver the old process's exit event
        // while the workspace is still replacing the surface.
        guard completion.wait(timeout: .now() + 7) == .success else {
            logger.error("Timed out waiting for the local terminal daemon to close")
            return false
        }
        return process.terminationStatus == 0
    }

    private static var configuration: (URL, URL)? {
        guard let profile = Bundle.main.bundleIdentifier,
              let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        var executable = Bundle.main.resourceURL?.appendingPathComponent("bin/cmuxd-local-pty")
#if DEBUG
        if let override = ProcessInfo.processInfo.environment["CMUX_LOCAL_PTY_BIN"], override.hasPrefix("/") {
            executable = URL(fileURLWithPath: override)
        }
#endif
        guard let executable, FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        let root = applicationSupport.appendingPathComponent(profile, isDirectory: true)
            .appendingPathComponent("local-terminals", isDirectory: true)
        return (executable, root)
    }

    private static func arguments(slot: UUID, directory: URL) -> [String] {
        ["--state-dir", directory.path, "--slot", slot.uuidString.lowercased()]
    }

    private static func quote(_ argument: String) -> String {
        "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
