extension WorkflowRunState {
    /// A worker session (or a bare resume of it) started; the worker and its block become running.
    public mutating func applyParallelWorkerSpawned(blockID: String, workerID: String, sessionID: String, promptSent: String, at nowMs: Double) {
        updateParallel(blockID) { block, parallel in
            parallel.updateWorker(workerID) { worker in
                worker.sessions.append(BlockSessionRecord(sessionID: sessionID, iteration: worker.sessions.count, promptSent: promptSent, startedAtMs: nowMs))
                worker.status = .running
                worker.startedAtMs = worker.startedAtMs ?? nowMs
            }
            block.status = .running
            block.startedAtMs = block.startedAtMs ?? nowMs
        }
    }

    /// Records a worker turn's last assistant text.
    public mutating func applyParallelWorkerOutput(blockID: String, workerID: String, output: String) {
        updateParallel(blockID) { _, parallel in
            parallel.updateWorker(workerID) { worker in
                guard !worker.sessions.isEmpty else { return }
                worker.sessions[worker.sessions.count - 1].workerOutput = output
            }
        }
    }

    /// A worker turn ended: the worker waits for the orchestrator.
    public mutating func applyParallelWorkerStopped(blockID: String, workerID: String, at nowMs: Double) {
        updateParallel(blockID) { _, parallel in
            parallel.updateWorker(workerID) { worker in
                worker.status = .judging
                if !worker.sessions.isEmpty { worker.sessions[worker.sessions.count - 1].endedAtMs = nowMs }
            }
        }
    }

    /// Applies the orchestrator's judgement of a worker, then derives the block status from all its parts.
    /// The run status is left alone: a stuck worker keeps the run running.
    public mutating func applyParallelWorkerDecision(blockID: String, workerID: String, decision: OrchestratorDecision, at nowMs: Double) {
        updateParallel(blockID) { block, parallel in
            parallel.updateWorker(workerID) { worker in
                switch decision {
                case let .success(summary), let .loopDone(summary):
                    if !worker.sessions.isEmpty { worker.sessions[worker.sessions.count - 1].summary = summary }
                    worker.status = .done
                    worker.endedAtMs = nowMs
                    worker.stuckReason = nil
                case let .failed(reason):
                    worker.status = .failed
                    worker.failureReason = reason
                    worker.endedAtMs = nowMs
                case let .needsInput(reason):
                    worker.status = .stuck
                    worker.stuckReason = reason
                }
            }
            Self.rebuildStatus(of: &block, parallel: parallel)
        }
    }

    /// A worker's session broke: the worker and its block fail with `reason`.
    public mutating func applyParallelWorkerCrashed(blockID: String, workerID: String, reason: String, at nowMs: Double) {
        updateParallel(blockID) { block, parallel in
            parallel.updateWorker(workerID) { worker in
                worker.status = .failed
                worker.sessions = Self.closingOpenSessions(worker.sessions, at: nowMs)
                worker.failureReason = reason
                worker.endedAtMs = nowMs
            }
            block.status = .failed
            block.failureReason = reason
            block.endedAtMs = nowMs
        }
    }

    /// The merger session started.
    public mutating func applyMergerSpawned(blockID: String, sessionID: String, promptSent: String, at nowMs: Double) {
        updateParallel(blockID) { block, parallel in
            parallel.mergerSessions.append(BlockSessionRecord(sessionID: sessionID, iteration: parallel.mergerSessions.count, promptSent: promptSent, startedAtMs: nowMs))
            parallel.mergerStatus = .running
            parallel.mergerStuckReason = nil
            block.status = .running
        }
    }

    /// Records the merger turn's last assistant text.
    public mutating func applyMergerOutput(blockID: String, output: String) {
        updateParallel(blockID) { _, parallel in
            guard !parallel.mergerSessions.isEmpty else { return }
            parallel.mergerSessions[parallel.mergerSessions.count - 1].workerOutput = output
        }
    }

    /// The merger turn ended: it waits for the orchestrator.
    public mutating func applyMergerStopped(blockID: String, at nowMs: Double) {
        updateParallel(blockID) { _, parallel in
            if !parallel.mergerSessions.isEmpty { parallel.mergerSessions[parallel.mergerSessions.count - 1].endedAtMs = nowMs }
            parallel.mergerStatus = .judging
        }
    }

    /// Applies the orchestrator's judgement of the merger; unlike a worker's, it moves the run too.
    public mutating func applyMergerDecision(blockID: String, decision: OrchestratorDecision, at nowMs: Double) {
        updateParallel(blockID) { block, parallel in
            switch decision {
            case let .success(summary), let .loopDone(summary):
                if !parallel.mergerSessions.isEmpty { parallel.mergerSessions[parallel.mergerSessions.count - 1].summary = summary }
                parallel.mergerStatus = .done
                parallel.mergerStuckReason = nil
                block.status = .done
                block.endedAtMs = nowMs
                block.stuckReason = nil
            case let .failed(reason):
                parallel.mergerStatus = .failed
                block.status = .failed
                block.failureReason = reason
                block.endedAtMs = nowMs
            case let .needsInput(reason):
                parallel.mergerStatus = .stuck
                parallel.mergerStuckReason = reason
                block.status = .stuck
                block.stuckReason = reason
            }
        }
        switch decision {
        case .needsInput:
            status = .pausedNeedsInput
        case .failed:
            status = .failed
            endedAtMs = nowMs
        case .success, .loopDone:
            status = .running
            endedAtMs = nil
            finalizeIfComplete(at: nowMs)
        }
    }

    /// The merger's session broke: the merger and its block fail with `reason`.
    public mutating func applyMergerCrashed(blockID: String, reason: String, at nowMs: Double) {
        updateParallel(blockID) { block, parallel in
            parallel.mergerSessions = Self.closingOpenSessions(parallel.mergerSessions, at: nowMs)
            parallel.mergerStatus = .failed
            block.status = .failed
            block.failureReason = reason
            block.endedAtMs = nowMs
        }
    }

    /// Block status from its parts: failed if any part failed, else stuck (with every reason) if any
    /// part waits on a person, else running again if it was stuck.
    static func rebuildStatus(of block: inout BlockRun, parallel: ParallelRunState) {
        let anyFailed = parallel.workerRuns.contains { $0.status == .failed } || parallel.mergerStatus == .failed
        let anyStuck = parallel.workerRuns.contains { $0.status == .stuck } || parallel.mergerStatus == .stuck
        if anyFailed {
            block.status = .failed
        } else if anyStuck {
            block.status = .stuck
            block.stuckReason = parallel.stuckReasons
        } else {
            if block.status == .stuck { block.status = .running }
            block.stuckReason = nil
        }
    }

    /// Applies `change` to the block and its parallel state; blocks without one are left alone.
    private mutating func updateParallel(_ blockID: String, _ change: (inout BlockRun, inout ParallelRunState) -> Void) {
        updateBlock(blockID) { block in
            guard var parallel = block.parallel else { return }
            change(&block, &parallel)
            block.parallel = parallel
        }
    }
}
