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

    /// What the daemon reports for a saved slot when the app restores it.
    enum SlotState: String {
        /// A daemon still runs the slot: reattach, never start a second agent.
        case live
        /// No daemon and not closed (the Mac restarted): start the slot again
        /// and let the agent resume like a plain surface does.
        case gone
        /// The slot was closed explicitly; it is never started again.
        case closed
        /// The daemon could not answer; restore keeps the reattach path.
        case unknown
    }

    /// Asks the daemon binary for a slot's state. Runs a short process
    /// synchronously (a few ms; at most 3 s when the slot's control lock is
    /// held by an attachment that is starting) and never creates state.
    static func slotState(slot: UUID) -> SlotState {
        guard let (executable, stateDirectory) = configuration else { return .unknown }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["local-pty", "status"] + arguments(slot: slot, directory: stateDirectory)
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        let completion = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in completion.signal() }
        do {
            try process.run()
        } catch {
            logger.error("Could not ask the local terminal daemon for a slot state: \(error.localizedDescription, privacy: .private)")
            return .unknown
        }
        guard completion.wait(timeout: .now() + 3) == .success else {
            process.terminate()
            logger.error("Timed out asking the local terminal daemon for a slot state")
            return .unknown
        }
        let answer = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard process.terminationStatus == 0,
              let state = SlotState(rawValue: answer.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return .unknown
        }
        return state
    }

    /// Ends, off the main thread, every slot of this profile that no live
    /// surface owns: an orphan's daemon and agent are stopped and its state
    /// removed; old closed slots are removed. Slots started at or after
    /// `before` are left alone, so a surface created meanwhile survives.
    static func sweep(keeping slots: Set<UUID>, before: Date) {
        guard let (executable, stateDirectory) = configuration else { return }
        let keep = slots.map { $0.uuidString.lowercased() }.sorted().joined(separator: ",")
        let process = Process()
        process.executableURL = executable
        process.arguments = [
            "local-pty", "sweep", "--state-dir", stateDirectory.path,
            "--keep", keep, "--before", String(Int64(before.timeIntervalSince1970)),
        ]
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        // Read to the end before waiting, so a long report cannot fill the
        // pipe and stall the sweep.
        DispatchQueue.global(qos: .utility).async {
            do {
                try process.run()
            } catch {
                logger.error("Could not start the local terminal sweep: \(error.localizedDescription, privacy: .private)")
                return
            }
            let report = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            logger.notice("Local terminal sweep exited \(process.terminationStatus, privacy: .public): \(report, privacy: .public)")
        }
    }

    /// Records that a respawned persistent terminal started before the
    /// snapshot naming its new slot could be written.
    static func noteUnsavedReplacement(slot: UUID) {
        logger.error("Started a respawned local terminal before its slot \(slot.uuidString, privacy: .public) was saved")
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

extension AppDelegate {
    /// The persistent-terminal slots a snapshot saved, by workspace id.
    static func localPTYSlotsByWorkspace(in snapshot: AppSessionSnapshot) -> [UUID: Set<UUID>] {
        var slots: [UUID: Set<UUID>] = [:]
        for workspace in snapshot.windows.flatMap(\.tabManager.workspaces) {
            guard let workspaceId = workspace.workspaceId else { continue }
            let saved = workspace.panels.compactMap { $0.terminal?.localPTYSlot }
            if !saved.isEmpty { slots[workspaceId, default: []].formUnion(saved) }
        }
        return slots
    }

    /// Runs once after a successful startup restore: ends the local terminal
    /// daemons, and their agents, that no restored surface owns (a workspace
    /// that was not restored, a slot left by a crash, old closed slots).
    /// Kept: every live terminal panel's slot, and every slot the snapshot
    /// saved for a workspace that is live now. A launch whose snapshot was
    /// missing or unreadable never sweeps, so it cannot end agents it failed
    /// to read. Main thread; the sweep itself runs in the background.
    func sweepUnownedLocalPTYSlots(savedSlotsByWorkspace: [UUID: Set<UUID>]) {
        var keep: Set<UUID> = []
        for manager in liveWorkspaceIdentityTabManagers() {
            for workspace in manager.tabs {
                keep.formUnion(savedSlotsByWorkspace[workspace.id] ?? [])
                for panel in workspace.panels.values {
                    if let slot = (panel as? TerminalPanel)?.localPTYSlot { keep.insert(slot) }
                }
            }
        }
        LocalTerminalPTY.sweep(keeping: keep, before: Date())
    }
}
