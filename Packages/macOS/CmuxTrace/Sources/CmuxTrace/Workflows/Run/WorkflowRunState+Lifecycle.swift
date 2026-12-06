extension WorkflowRunState {
    /// The block failed for `reason`: its open sessions close, its parallel parts stop, and the run fails.
    public mutating func applyBlockCrashed(blockID: String, reason: String, at nowMs: Double) {
        updateBlock(blockID) { block in
            block.status = .failed
            block.sessions = Self.closingOpenSessions(block.sessions, at: nowMs)
            block.parallel = block.parallel.map { Self.interrupting($0, at: nowMs) }
            block.failureReason = reason
            block.endedAtMs = nowMs
        }
        status = .failed
        endedAtMs = nowMs
    }

    /// Stop: every unfinished block, worker and merger becomes interrupted and every open session closes.
    /// A block that never started keeps no end time.
    public mutating func applyInterrupted(at nowMs: Double) {
        status = .interrupted
        endedAtMs = nowMs
        for index in blocks.indices {
            var block = blocks[index]
            if !block.status.isTerminal {
                block.status = .interrupted
                if block.startedAtMs != nil { block.endedAtMs = block.endedAtMs ?? nowMs }
            }
            block.sessions = Self.closingOpenSessions(block.sessions, at: nowMs)
            block.parallel = block.parallel.map { Self.interrupting($0, at: nowMs) }
            blocks[index] = block
        }
    }

    /// Rerun of a failed run: same id, name and folder, every block from scratch, except finished input
    /// tables, which are kept and re-seed their variable so nobody types them again.
    public mutating func applyRerunAll(at nowMs: Double) {
        var fresh = WorkflowRunState(starting: workflowSnapshot, runID: runID, startedAtMs: nowMs, cwd: cwd)
        fresh.name = name
        for index in fresh.blocks.indices {
            let blockID = fresh.blocks[index].blockID
            guard case let .input(input)? = workflowSnapshot.block(withID: blockID),
                  let previous = blockRun(blockID), previous.status == .done, let output = previous.output
            else { continue }
            if let outputVar = input.outputVar { fresh.variables[outputVar] = output }
            fresh.blocks[index] = previous
        }
        self = fresh
    }

    /// Resume of an interrupted run: interrupted and failed blocks become pending again; kinds that
    /// restart fresh (pool, map, llm, reduce, evaluator) also drop their sessions, while workers, loops
    /// and parallel blocks keep theirs to resume the same conversations.
    public mutating func applyResumeInterrupted() {
        status = .running
        endedAtMs = nil
        for index in blocks.indices where blocks[index].status == .interrupted || blocks[index].status == .failed {
            blocks[index].status = .pending
            blocks[index].startedAtMs = nil
            blocks[index].endedAtMs = nil
            blocks[index].stuckReason = nil
            blocks[index].failureReason = nil
            if workflowSnapshot.block(withID: blocks[index].blockID)?.kind.restartsSessionsOnResume == true {
                blocks[index].sessions = []
                blocks[index].orchestratorSessionID = nil
            }
        }
    }

    /// Sends the blocks of a loop range back to pending for the next iteration: outputs, logs, reasons
    /// and output variables are cleared, sessions and start times are kept (later turns resume them).
    public mutating func resetBlocksForLoopIteration(_ blockIDs: [String]) {
        let range = Set(blockIDs)
        for block in workflowSnapshot.blocks where range.contains(block.id) {
            if let outputVar = block.outputVariable { variables[outputVar] = nil }
        }
        if status == .completed {
            status = .running
            endedAtMs = nil
        }
        for index in blocks.indices where range.contains(blocks[index].blockID) {
            blocks[index].status = .pending
            blocks[index].output = nil
            blocks[index].logTail = nil
            blocks[index].stuckReason = nil
            blocks[index].failureReason = nil
            blocks[index].endedAtMs = nil
            guard var parallel = blocks[index].parallel else { continue }
            for worker in parallel.workerRuns.indices {
                parallel.workerRuns[worker].status = .pending
                parallel.workerRuns[worker].stuckReason = nil
                parallel.workerRuns[worker].failureReason = nil
                parallel.workerRuns[worker].endedAtMs = nil
            }
            parallel.mergerStatus = .pending
            parallel.mergerStuckReason = nil
            blocks[index].parallel = parallel
        }
    }

    /// Ends the run once no block is pending or stuck: failed if any block failed, else completed.
    public mutating func finalizeIfComplete(at nowMs: Double) {
        guard !blocks.contains(where: { $0.status == .pending || $0.status == .stuck }) else { return }
        status = blocks.contains { $0.status == .failed } ? .failed : .completed
        endedAtMs = nowMs
    }

    /// Sets a run variable.
    public mutating func setVariable(_ name: String, to value: String) {
        variables[name] = value
    }

    static func closingOpenSessions(_ sessions: [BlockSessionRecord], at nowMs: Double) -> [BlockSessionRecord] {
        sessions.map { session in
            var closed = session
            if closed.endedAtMs == nil { closed.endedAtMs = nowMs }
            return closed
        }
    }

    static func interrupting(_ parallel: ParallelRunState, at nowMs: Double) -> ParallelRunState {
        var result = parallel
        for index in result.workerRuns.indices {
            var worker = result.workerRuns[index]
            if !worker.status.isTerminal {
                worker.status = .interrupted
                if worker.startedAtMs != nil { worker.endedAtMs = worker.endedAtMs ?? nowMs }
            }
            worker.sessions = closingOpenSessions(worker.sessions, at: nowMs)
            result.workerRuns[index] = worker
        }
        result.mergerSessions = closingOpenSessions(result.mergerSessions, at: nowMs)
        if !result.mergerStatus.isTerminal { result.mergerStatus = .interrupted }
        return result
    }
}
