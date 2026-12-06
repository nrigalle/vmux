import Darwin
import Foundation

/// Runs one script as a child process and collects its output within a size limit.
///
/// Output streams line by line to the caller's log. Past ``maxOutputBytes`` of combined output the
/// process is stopped, as it is when the calling task is cancelled: SIGTERM, then SIGKILL after
/// ``killGrace`` if it is still alive.
struct ScriptProcess: Sendable {
    static let maxSourceBytes = 1 << 20
    static let maxOutputBytes = 5 << 20
    static let killGrace: Duration = .seconds(3)

    /// Environment the script inherits before run variables are added.
    let baseEnvironment: [String: String]

    func run(
        _ interpreter: ScriptBlock.Interpreter,
        code: String,
        workingDirectory: String,
        variables: [String: String],
        log: @escaping @Sendable (String) -> Void
    ) async throws -> WorkflowScriptResult {
        guard code.utf8.count <= Self.maxSourceBytes else {
            throw WorkflowStepError(reason: "Script source is larger than 1 MiB.")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments(interpreter, code: code)
        process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)
        process.environment = baseEnvironment.merging(variables) { _, variable in variable }
        let standardOutput = Pipe()
        let standardError = Pipe()
        process.standardOutput = standardOutput
        process.standardError = standardError
        process.standardInput = FileHandle.nullDevice

        let exit = AsyncStream<Int32>.makeStream()
        process.terminationHandler = { finished in
            exit.continuation.yield(finished.terminationStatus)
            exit.continuation.finish()
        }
        do {
            try process.run()
        } catch {
            throw WorkflowStepError(reason: "Could not start the script: \(error.localizedDescription)")
        }

        let budget = OutputBudget(limit: Self.maxOutputBytes)
        let stop = { @Sendable in Self.stop(process) }
        return try await withTaskCancellationHandler {
            async let out = Self.collect(standardOutput.fileHandleForReading, budget: budget, log: log, onOverflow: stop)
            async let err = Self.collect(standardError.fileHandleForReading, budget: budget, log: log, onOverflow: stop)
            let (outText, errText) = await (out, err)
            var status: Int32 = 1
            for await code in exit.stream { status = code }
            if Task.isCancelled { throw CancellationError() }
            if await budget.overflowed {
                throw WorkflowStepError(reason: "Script output exceeded 5 MiB, so the script was stopped.")
            }
            return WorkflowScriptResult(exitCode: status, standardOutput: outText, standardError: errText)
        } onCancel: {
            stop()
        }
    }

    private func arguments(_ interpreter: ScriptBlock.Interpreter, code: String) -> [String] {
        switch interpreter {
        case .bash: return ["bash", "-c", code]
        case .sh: return ["sh", "-c", code]
        case .python: return ["python3", "-c", code]
        case .node: return ["node", "-e", code]
        }
    }

    /// Reads a pipe to its end without blocking a thread, forwarding lines to `log` and keeping the
    /// text within the shared budget; past the budget the rest is drained and dropped.
    private static func collect(
        _ handle: FileHandle,
        budget: OutputBudget,
        log: @escaping @Sendable (String) -> Void,
        onOverflow: @escaping @Sendable () -> Void
    ) async -> String {
        var collected: [UInt8] = []
        var line: [UInt8] = []
        var isOverflowing = false
        do {
            for try await byte in handle.bytes {
                if isOverflowing { continue }
                line.append(byte)
                guard byte == 0x0A || line.count >= 16_384 else { continue }
                if await budget.consume(line.count) {
                    collected += line
                    log(String(decoding: line, as: UTF8.self))
                } else {
                    isOverflowing = true
                    onOverflow()
                }
                line.removeAll(keepingCapacity: true)
            }
        } catch {
            // A closed pipe ends the output like end-of-file.
        }
        if !isOverflowing, !line.isEmpty, await budget.consume(line.count) {
            collected += line
            log(String(decoding: line, as: UTF8.self))
        }
        return String(decoding: collected, as: UTF8.self)
    }

    /// Asks the process to end, then kills it if it is still running after the grace period.
    private static func stop(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        Task.detached {
            try? await Task.sleep(for: killGrace)
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}
