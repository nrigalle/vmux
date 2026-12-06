@testable import CmuxTrace

/// A step runner answering from test-set results and recording every call. A held script runs until
/// the test finishes it; a Stop cancels it.
@MainActor
final class ScriptedStepRunner: WorkflowStepRunner {
    /// One script the engine ran.
    struct ScriptCall {
        let interpreter: ScriptBlock.Interpreter
        let code: String
        let workingDirectory: String
        let variables: [String: String]
        let log: @Sendable (String) -> Void
    }

    /// One HTTP request the engine sent.
    struct Request: Hashable {
        let method: HTTPBlock.Method
        let url: String
        let headers: [HTTPBlock.Header]
        let body: String?
    }

    /// What every script returns.
    var scriptResult = WorkflowScriptResult(exitCode: 0, standardOutput: "", standardError: "")
    /// Whether scripts run until ``finishScript()``.
    var holdsScripts = false
    /// Whether a held script keeps running when its task is cancelled, as a slow-to-die process would.
    var scriptsIgnoreCancellation = false
    /// What every request returns.
    var response = WorkflowHTTPResult(status: 200, body: "")
    /// Readable files by path; writes land here too.
    var files: [String: String] = [:]

    private(set) var scripts: [ScriptCall] = []
    private(set) var requests: [Request] = []
    private(set) var fileRoots: [String] = []
    private let conditions: ConditionWaiter
    private var runningScript: CheckedContinuation<WorkflowScriptResult?, Never>?

    init(conditions: ConditionWaiter) {
        self.conditions = conditions
    }

    /// Whether a held script is running.
    var isScriptRunning: Bool { runningScript != nil }

    func runScript(
        _ interpreter: ScriptBlock.Interpreter,
        code: String,
        workingDirectory: String,
        variables: [String: String],
        log: @escaping @Sendable (String) -> Void
    ) async throws -> WorkflowScriptResult {
        scripts.append(ScriptCall(interpreter: interpreter, code: code, workingDirectory: workingDirectory, variables: variables, log: log))
        conditions.changed()
        guard holdsScripts else { return scriptResult }
        if scriptsIgnoreCancellation {
            return await withCheckedContinuation { continuation in
                runningScript = continuation
                conditions.changed()
            } ?? scriptResult
        }
        let result: WorkflowScriptResult? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: nil)
                } else {
                    runningScript = continuation
                }
                conditions.changed()
            }
        } onCancel: {
            Task { @MainActor in self.endScript(with: nil) }
        }
        guard let result else { throw CancellationError() }
        return result
    }

    /// Ends the held script with ``scriptResult``.
    func finishScript() {
        endScript(with: scriptResult)
    }

    func send(method: HTTPBlock.Method, url: String, headers: [HTTPBlock.Header], body: String?) async throws -> WorkflowHTTPResult {
        requests.append(Request(method: method, url: url, headers: headers, body: body))
        return response
    }

    func readFile(_ path: String, root: String) async throws -> String {
        fileRoots.append(root)
        guard let content = files[path] else { throw WorkflowStepError(reason: "Could not read \"\(path)\".") }
        return content
    }

    func writeFile(_ path: String, content: String, root: String) async throws {
        fileRoots.append(root)
        files[path] = content
    }

    private func endScript(with result: WorkflowScriptResult?) {
        runningScript?.resume(returning: result)
        runningScript = nil
    }
}
