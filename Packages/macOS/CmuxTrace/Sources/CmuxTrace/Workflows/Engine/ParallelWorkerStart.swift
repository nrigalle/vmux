import Foundation

/// A parallel worker whose first turn is running, handed to the task that drives its turns.
struct ParallelWorkerStart: Sendable {
    /// The worker.
    let worker: WorkerBlock
    /// Its running session.
    let session: any WorkflowSession
    /// When its first turn started, the point its turn end is awaited from.
    let since: Date
    /// The prompt it was sent, which its judge checks the turns against.
    let goal: String
    /// Whether the session is an agent conversation, which stays open between turns instead of being
    /// killed and resumed.
    let isAgent: Bool
}
