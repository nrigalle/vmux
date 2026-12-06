/// A judge's decision and the session that made it.
public struct WorkflowJudgement: Sendable, Hashable {
    /// What the judge decided.
    public let decision: OrchestratorDecision
    /// Session that judged, nil when no session could start.
    public let sessionID: String?

    /// Creates a judgement.
    public init(decision: OrchestratorDecision, sessionID: String?) {
        self.decision = decision
        self.sessionID = sessionID
    }
}
