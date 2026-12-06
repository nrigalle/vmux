extension WorkflowRunState {
    // Routes a session event to the reducers of whoever owns the session, as Claude Trace's linear,
    // parallel-worker and merger mutator sets do. Pool items are sessions of their block.

    /// The session in `key` started, or resumed with `promptSent` (empty for a bare resume).
    mutating func applySessionSpawned(_ key: WorkflowSessionKey, sessionID: String, promptSent: String, at nowMs: Double) {
        switch key.slot {
        case .main, .poolItem:
            applyBlockSpawned(blockID: key.blockID, sessionID: sessionID, promptSent: promptSent, at: nowMs)
        case let .worker(workerID):
            applyParallelWorkerSpawned(blockID: key.blockID, workerID: workerID, sessionID: sessionID, promptSent: promptSent, at: nowMs)
        case .merger:
            applyMergerSpawned(blockID: key.blockID, sessionID: sessionID, promptSent: promptSent, at: nowMs)
        }
    }

    /// The session's turn ended; its owner waits for the judge.
    mutating func applySessionStopped(_ key: WorkflowSessionKey, at nowMs: Double) {
        switch key.slot {
        case .main, .poolItem:
            applyBlockStopped(blockID: key.blockID, at: nowMs)
        case let .worker(workerID):
            applyParallelWorkerStopped(blockID: key.blockID, workerID: workerID, at: nowMs)
        case .merger:
            applyMergerStopped(blockID: key.blockID, at: nowMs)
        }
    }

    /// Records the last answer of the session's turn.
    mutating func applySessionOutput(_ key: WorkflowSessionKey, output: String) {
        switch key.slot {
        case .main, .poolItem:
            applyWorkerOutput(blockID: key.blockID, output: output)
        case let .worker(workerID):
            applyParallelWorkerOutput(blockID: key.blockID, workerID: workerID, output: output)
        case .merger:
            applyMergerOutput(blockID: key.blockID, output: output)
        }
    }

    /// Applies the judge's decision on the session's turn.
    mutating func applySessionDecision(_ key: WorkflowSessionKey, decision: OrchestratorDecision, at nowMs: Double) {
        switch key.slot {
        case .main, .poolItem:
            applyDecision(blockID: key.blockID, decision: decision, at: nowMs)
        case let .worker(workerID):
            applyParallelWorkerDecision(blockID: key.blockID, workerID: workerID, decision: decision, at: nowMs)
        case .merger:
            applyMergerDecision(blockID: key.blockID, decision: decision, at: nowMs)
        }
    }

    /// A person answered what the session of `key` waited on: its owner runs again, and the run leaves
    /// its pause once no other part waits on a person.
    mutating func applySessionResumed(_ key: WorkflowSessionKey) {
        updateBlock(key.blockID) { block in
            switch key.slot {
            case .main, .poolItem:
                guard block.status == .stuck else { return }
                block.status = .running
                block.stuckReason = nil
            case let .worker(workerID):
                guard var parallel = block.parallel else { return }
                parallel.updateWorker(workerID) { worker in
                    guard worker.status == .stuck else { return }
                    worker.status = .running
                    worker.stuckReason = nil
                }
                Self.rebuildStatus(of: &block, parallel: parallel)
                block.parallel = parallel
            case .merger:
                guard var parallel = block.parallel, parallel.mergerStatus == .stuck else { return }
                parallel.mergerStatus = .running
                parallel.mergerStuckReason = nil
                block.parallel = parallel
                block.status = .running
                block.stuckReason = nil
            }
        }
        // Running unless another part still waits on a person.
        if status == .pausedNeedsInput {
            status = .running
            if needsAttention { status = .pausedNeedsInput }
        }
    }

    /// The session broke or could not start: its owner fails with `reason`.
    mutating func applySessionCrashed(_ key: WorkflowSessionKey, reason: String, at nowMs: Double) {
        switch key.slot {
        case .main, .poolItem:
            applyBlockCrashed(blockID: key.blockID, reason: reason, at: nowMs)
        case let .worker(workerID):
            applyParallelWorkerCrashed(blockID: key.blockID, workerID: workerID, reason: reason, at: nowMs)
        case .merger:
            applyMergerCrashed(blockID: key.blockID, reason: reason, at: nowMs)
        }
    }
}
