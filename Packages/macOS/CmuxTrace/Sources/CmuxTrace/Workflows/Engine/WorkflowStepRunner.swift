/// Runs the steps that need no agent: scripts, HTTP requests and file reads or writes.
///
/// No step has a timeout (a script or a request may legitimately take long); stopping the run cancels
/// the calling task, which must end the step promptly.
public protocol WorkflowStepRunner: Sendable {
    /// Runs `code` with an interpreter in `workingDirectory`, run variables exported to its environment.
    /// - Parameter log: Receives output lines as they arrive.
    /// - Returns: Exit code and the captured output.
    func runScript(
        _ interpreter: ScriptBlock.Interpreter,
        code: String,
        workingDirectory: String,
        variables: [String: String],
        log: @escaping @Sendable (String) -> Void
    ) async throws -> WorkflowScriptResult

    /// Sends a request and returns the status and body.
    func send(method: HTTPBlock.Method, url: String, headers: [HTTPBlock.Header], body: String?) async throws -> WorkflowHTTPResult

    /// Reads a UTF-8 file inside `root`.
    func readFile(_ path: String, root: String) async throws -> String

    /// Writes a UTF-8 file inside `root`, creating its folder.
    func writeFile(_ path: String, content: String, root: String) async throws
}
