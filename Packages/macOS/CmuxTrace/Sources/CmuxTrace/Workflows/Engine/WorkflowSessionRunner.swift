/// Starts and judges the interactive sessions of workflow runs.
public protocol WorkflowSessionRunner: Sendable {
    /// Starts a session and returns once the agent is running it.
    /// - Throws: ``WorkflowSessionError`` with a reason a person can act on.
    func start(_ request: WorkflowSessionRequest) async throws -> any WorkflowSession
    /// Asks a fresh session whether the step reached its goal; never throws, degrades to needs-input.
    func judge(goal: String, transcriptPath: String, request: WorkflowSessionRequest) async -> WorkflowJudgement
    /// Ends every session still running for `runID`.
    func endSessions(ofRun runID: String) async
}
