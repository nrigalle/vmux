/// The run state of one worker inside a parallel block.
public struct ParallelWorkerRun: Sendable, Hashable {
    /// The worker's id inside its block.
    public var workerBlockID: String
    /// Where the worker stands.
    public var status: BlockStatus
    /// Sessions and resumed turns, in order.
    public var sessions: [BlockSessionRecord]
    /// Why the worker waits on a person.
    public var stuckReason: String?
    /// Why the worker failed.
    public var failureReason: String?
    /// First start, epoch milliseconds.
    public var startedAtMs: Double?
    /// End, epoch milliseconds.
    public var endedAtMs: Double?

    /// Creates a worker run.
    public init(
        workerBlockID: String,
        status: BlockStatus = .pending,
        sessions: [BlockSessionRecord] = [],
        stuckReason: String? = nil,
        failureReason: String? = nil,
        startedAtMs: Double? = nil,
        endedAtMs: Double? = nil
    ) {
        self.workerBlockID = workerBlockID
        self.status = status
        self.sessions = sessions
        self.stuckReason = stuckReason
        self.failureReason = failureReason
        self.startedAtMs = startedAtMs
        self.endedAtMs = endedAtMs
    }
}
