/// The run state of a parallel block: its workers and its merger.
public struct ParallelRunState: Sendable, Hashable {
    /// Workers in definition order.
    public var workerRuns: [ParallelWorkerRun]
    /// Merger sessions, in order.
    public var mergerSessions: [BlockSessionRecord]
    /// Where the merger stands.
    public var mergerStatus: BlockStatus
    /// Why the merger waits on a person.
    public var mergerStuckReason: String?

    /// Creates a parallel state.
    public init(
        workerRuns: [ParallelWorkerRun],
        mergerSessions: [BlockSessionRecord] = [],
        mergerStatus: BlockStatus = .pending,
        mergerStuckReason: String? = nil
    ) {
        self.workerRuns = workerRuns
        self.mergerSessions = mergerSessions
        self.mergerStatus = mergerStatus
        self.mergerStuckReason = mergerStuckReason
    }

    /// The failure reason of the first failed worker in definition order, then the merger's.
    ///
    /// When one worker fails and its siblings are stopped, the block reports the real failure rather
    /// than the siblings' interruption.
    public func firstFailureReason(mergerReason: String? = nil) -> String? {
        workerRuns.first { $0.status == .failed && $0.failureReason != nil }?.failureReason
            ?? (mergerStatus == .failed ? mergerReason : nil)
    }

    /// Stuck reasons as `worker-id: reason | merger: reason`.
    var stuckReasons: String {
        var parts = workerRuns.compactMap { worker in
            worker.status == .stuck ? worker.stuckReason.flatMap { $0.isEmpty ? nil : "\(worker.workerBlockID): \($0)" } : nil
        }
        if mergerStatus == .stuck, let reason = mergerStuckReason, !reason.isEmpty {
            parts.append("merger: \(reason)")
        }
        return parts.joined(separator: " | ")
    }

    /// Applies `change` to the worker with `id`.
    mutating func updateWorker(_ id: String, _ change: (inout ParallelWorkerRun) -> Void) {
        for index in workerRuns.indices where workerRuns[index].workerBlockID == id {
            change(&workerRuns[index])
        }
    }
}
