/// Why the engine stopped advancing a run before its last block.
enum WorkflowEngineStop: Error, Sendable, Equatable {
    /// The person stopped the run.
    case interrupted
    /// An approval or input step waits on a person; the engine exits and the run stays paused.
    case paused
    /// A block failed with this reason; the run fails with it.
    case failed(String)
}
