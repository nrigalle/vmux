/// Runs workflow steps with the person's login-shell environment, resolved on first use: a script
/// calling `node` or a Homebrew `python3` works as it does in a terminal.
public actor LoginShellStepRunner: WorkflowStepRunner {
    private let environment: LoginShellEnvironment
    private var runner: SystemWorkflowStepRunner?

    /// Creates the runner.
    /// - Parameter environment: The person's login-shell environment.
    public init(environment: LoginShellEnvironment) {
        self.environment = environment
    }

    public func runScript(
        _ interpreter: ScriptBlock.Interpreter,
        code: String,
        workingDirectory: String,
        variables: [String: String],
        log: @escaping @Sendable (String) -> Void
    ) async throws -> WorkflowScriptResult {
        try await resolvedRunner().runScript(interpreter, code: code, workingDirectory: workingDirectory, variables: variables, log: log)
    }

    public func send(method: HTTPBlock.Method, url: String, headers: [HTTPBlock.Header], body: String?) async throws -> WorkflowHTTPResult {
        try await resolvedRunner().send(method: method, url: url, headers: headers, body: body)
    }

    public func readFile(_ path: String, root: String) async throws -> String {
        try await resolvedRunner().readFile(path, root: root)
    }

    public func writeFile(_ path: String, content: String, root: String) async throws {
        try await resolvedRunner().writeFile(path, content: content, root: root)
    }

    private func resolvedRunner() async -> SystemWorkflowStepRunner {
        if let runner { return runner }
        let resolved = SystemWorkflowStepRunner(environment: await environment.variables())
        runner = resolved
        return resolved
    }
}
