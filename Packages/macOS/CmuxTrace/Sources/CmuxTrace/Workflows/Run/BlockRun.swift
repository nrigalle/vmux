/// The run state of one top-level block.
public struct BlockRun: Sendable, Hashable {
    /// The block's id.
    public var blockID: String
    /// Where the block stands.
    public var status: BlockStatus
    /// Sessions and resumed turns, in order (pool items in start order).
    public var sessions: [BlockSessionRecord]
    /// Worker and merger state of a parallel block; nil for other kinds.
    public var parallel: ParallelRunState?
    /// Output of a step that produces one directly (deterministic, llm, map, pool, reduce, evaluator,
    /// condition, wait, approval, input); nil for session blocks, whose sessions carry the text.
    public var output: String?
    /// Tail of a script's combined output, at most ``WorkflowRunState/logTailLimit`` UTF-16 units.
    public var logTail: String?
    /// The latest judge session of a pool block.
    public var orchestratorSessionID: String?
    /// Why the block waits on a person.
    public var stuckReason: String?
    /// Why the block failed.
    public var failureReason: String?
    /// First start, epoch milliseconds.
    public var startedAtMs: Double?
    /// End, epoch milliseconds.
    public var endedAtMs: Double?

    /// Creates a block run.
    public init(
        blockID: String,
        status: BlockStatus = .pending,
        sessions: [BlockSessionRecord] = [],
        parallel: ParallelRunState? = nil,
        output: String? = nil,
        logTail: String? = nil,
        orchestratorSessionID: String? = nil,
        stuckReason: String? = nil,
        failureReason: String? = nil,
        startedAtMs: Double? = nil,
        endedAtMs: Double? = nil
    ) {
        self.blockID = blockID
        self.status = status
        self.sessions = sessions
        self.parallel = parallel
        self.output = output
        self.logTail = logTail
        self.orchestratorSessionID = orchestratorSessionID
        self.stuckReason = stuckReason
        self.failureReason = failureReason
        self.startedAtMs = startedAtMs
        self.endedAtMs = endedAtMs
    }

    /// The value `${blocks.ID.output}` resolves to: the output, else the latest merger text, else the
    /// latest session's answer or summary.
    public var resolvedOutput: String? {
        if let output { return output }
        if let merger = parallel?.mergerSessions.last, let text = merger.outputText { return text }
        return sessions.last?.outputText
    }

    /// The latest session, if any.
    public var latestSession: BlockSessionRecord? { sessions.last }
}
