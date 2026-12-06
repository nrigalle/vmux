public import Foundation

/// Runs script, HTTP and file steps on this Mac.
public struct SystemWorkflowStepRunner: WorkflowStepRunner {
    private let scripts: ScriptProcess
    private let http: BoundedHTTPClient
    private let files = WorkspaceFileAccess()

    /// Creates a runner.
    /// - Parameters:
    ///   - environment: Environment scripts start from, usually the user's login-shell environment so
    ///     tools such as `node` or `python3` resolve as they do in a terminal.
    ///   - session: URL session for HTTP steps.
    public init(environment: [String: String], session: URLSession = .shared) {
        scripts = ScriptProcess(baseEnvironment: environment)
        http = BoundedHTTPClient(session: session)
    }

    public func runScript(
        _ interpreter: ScriptBlock.Interpreter,
        code: String,
        workingDirectory: String,
        variables: [String: String],
        log: @escaping @Sendable (String) -> Void
    ) async throws -> WorkflowScriptResult {
        try await scripts.run(interpreter, code: code, workingDirectory: workingDirectory, variables: variables, log: log)
    }

    public func send(method: HTTPBlock.Method, url: String, headers: [HTTPBlock.Header], body: String?) async throws -> WorkflowHTTPResult {
        try await http.send(method: method, url: url, headers: headers, body: body)
    }

    public func readFile(_ path: String, root: String) async throws -> String {
        try files.read(path, root: root)
    }

    public func writeFile(_ path: String, content: String, root: String) async throws {
        try files.write(path, content: content, root: root)
    }
}
