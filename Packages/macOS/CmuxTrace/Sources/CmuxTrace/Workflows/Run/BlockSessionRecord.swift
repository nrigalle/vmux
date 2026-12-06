/// One Claude session (or one resumed turn of it) started for a block, a parallel worker or a merger.
public struct BlockSessionRecord: Sendable, Hashable {
    /// Claude session id, also the transcript file name; a resumed turn repeats its session's id.
    public var sessionID: String
    /// Position in its list when it was started.
    public var iteration: Int
    /// Exact prompt passed on the command line; empty for a bare resume.
    public var promptSent: String
    /// The orchestrator's one-line summary after a success, or the answer itself for pool items.
    public var summary: String?
    /// Last assistant text of the session's latest turn.
    public var workerOutput: String?
    /// Judged outcome, recorded for pool items only.
    public var verdict: SessionVerdict?
    /// Start time, epoch milliseconds.
    public var startedAtMs: Double
    /// End of the turn, epoch milliseconds; nil while it runs.
    public var endedAtMs: Double?

    /// Creates a record.
    /// - Parameters:
    ///   - sessionID: Claude session id.
    ///   - iteration: Position in its list.
    ///   - promptSent: Prompt sent.
    ///   - summary: Summary.
    ///   - workerOutput: Last answer.
    ///   - verdict: Pool verdict.
    ///   - startedAtMs: Start time.
    ///   - endedAtMs: End time.
    public init(
        sessionID: String,
        iteration: Int,
        promptSent: String,
        summary: String? = nil,
        workerOutput: String? = nil,
        verdict: SessionVerdict? = nil,
        startedAtMs: Double,
        endedAtMs: Double? = nil
    ) {
        self.sessionID = sessionID
        self.iteration = iteration
        self.promptSent = promptSent
        self.summary = summary
        self.workerOutput = workerOutput
        self.verdict = verdict
        self.startedAtMs = startedAtMs
        self.endedAtMs = endedAtMs
    }

    /// The session's text for downstream steps: its answer, else its summary.
    var outputText: String? { workerOutput ?? summary }
}
