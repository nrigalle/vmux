extension WorkflowRunState {
    /// A session (or a resumed turn) started for a top-level block; the block becomes running.
    /// - Parameters:
    ///   - blockID: The block.
    ///   - sessionID: Claude session id.
    ///   - promptSent: Prompt passed on the command line, empty for a bare resume.
    ///   - nowMs: Current time.
    public mutating func applyBlockSpawned(blockID: String, sessionID: String, promptSent: String, at nowMs: Double) {
        updateBlock(blockID) { block in
            block.sessions.append(BlockSessionRecord(sessionID: sessionID, iteration: block.sessions.count, promptSent: promptSent, startedAtMs: nowMs))
            block.status = .running
            block.startedAtMs = block.startedAtMs ?? nowMs
        }
    }

    /// Records the latest turn's last assistant text on the block's latest session.
    public mutating func applyWorkerOutput(blockID: String, output: String) {
        updateBlock(blockID) { block in
            guard !block.sessions.isEmpty else { return }
            block.sessions[block.sessions.count - 1].workerOutput = output
        }
    }

    /// A pool item's session answered: its text becomes both its output and its summary. The item is the
    /// latest record of that session, since an agent lane's items share its session one after the other.
    public mutating func applyBlockSessionFinished(blockID: String, sessionID: String, output: String, at nowMs: Double) {
        updateBlock(blockID) { block in
            guard let index = block.sessions.lastIndex(where: { $0.sessionID == sessionID }) else { return }
            block.sessions[index].workerOutput = output
            block.sessions[index].summary = output
            block.sessions[index].endedAtMs = nowMs
        }
    }

    /// The latest turn ended: the block waits for the orchestrator.
    public mutating func applyBlockStopped(blockID: String, at nowMs: Double) {
        updateBlock(blockID) { block in
            block.status = .judging
            if !block.sessions.isEmpty {
                block.sessions[block.sessions.count - 1].endedAtMs = nowMs
            }
        }
    }

    /// Applies the orchestrator's judgement of a top-level block.
    ///
    /// Success (or loop done) ends the block and completes the run when nothing is left; failure fails
    /// the block and the run; needs-input leaves the block stuck with its session alive and pauses the run.
    public mutating func applyDecision(blockID: String, decision: OrchestratorDecision, at nowMs: Double) {
        switch decision {
        case let .success(summary), let .loopDone(summary):
            updateBlock(blockID) { block in
                if !block.sessions.isEmpty {
                    block.sessions[block.sessions.count - 1].summary = summary
                }
                block.status = .done
                block.endedAtMs = nowMs
            }
            status = .running
            endedAtMs = nil
            finalizeIfComplete(at: nowMs)
        case let .failed(reason):
            applyBlockCrashed(blockID: blockID, reason: reason, at: nowMs)
        case let .needsInput(reason):
            applyNeedsInput(blockID: blockID, reason: reason)
        }
    }

    /// The block waits on a person; the run pauses.
    public mutating func applyNeedsInput(blockID: String, reason: String) {
        updateBlock(blockID) { block in
            block.status = .stuck
            block.stuckReason = reason
        }
        status = .pausedNeedsInput
    }

    /// Records a pool item's judged verdict on the latest record of its session.
    public mutating func applyBlockSessionVerdict(blockID: String, sessionID: String, verdict: SessionVerdict) {
        updateBlock(blockID) { block in
            guard let index = block.sessions.lastIndex(where: { $0.sessionID == sessionID }) else { return }
            block.sessions[index].verdict = verdict
        }
    }

    /// Records the latest judge session of a pool block.
    public mutating func applyPoolOrchestrator(blockID: String, sessionID: String) {
        updateBlock(blockID) { $0.orchestratorSessionID = sessionID }
    }
}
