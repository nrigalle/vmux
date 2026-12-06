extension WorkflowEngine {
    /// The run's task: dispatches blocks until none is pending or one stops the run, then ends every
    /// session the run still has (agents' included), as the `finally` of Claude Trace's `run` does, and
    /// leaves the engine idle.
    func drive(_ drive: Int) async {
        await dispatchBlocks()
        guard let current = run, current.drive == drive else { return }
        run?.isFinishing = true
        run?.sessions = [:]
        run?.agents = [:]
        run?.agentSteps = [:]
        for session in Array(current.sessions.values) + current.agents.values.map(\.session) {
            await session.dispose()
        }
        await sessionRunner.endSessions(ofRun: current.runID)
        run = nil
        let waiters = idleWaiters.values
        idleWaiters = [:]
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Runs the first pending block again and again, as `dispatchLoop` does. A block that ends well may
    /// send a loop range back to pending, then the agent sessions no later step needs are closed; one
    /// that throws ends the dispatch.
    private func dispatchBlocks() async {
        while !Task.isCancelled {
            guard let state = run?.state, let blockID = state.nextPendingBlockID,
                  let block = state.workflowSnapshot.block(withID: blockID)
            else { return }
            do {
                let completion = try await runBlock(block)
                await iterateLoopIfNeeded(after: block, completion: completion)
                await releaseAgentsNoLongerNeeded()
            } catch {
                await settle(block, stoppedBy: error)
                return
            }
        }
    }

    private func runBlock(_ block: WorkflowBlock) async throws -> BlockCompletion {
        switch block {
        case let .worker(worker):
            return try await runWorker(worker)
        case let .loop(loop):
            return try await runLoopEvaluator(loop)
        case let .parallel(parallel):
            return try await runParallel(parallel)
        case let .llm(llm):
            return try await runLLM(llm)
        case let .evaluator(evaluator):
            return try await runEvaluator(evaluator)
        case let .reduce(reduce):
            return try await runReduce(reduce)
        case let .map(map):
            return try await runMap(map)
        case let .pool(pool):
            return try await runPool(pool)
        case let .condition(condition):
            return try await runCondition(condition)
        case let .wait(wait):
            return try await runWait(wait)
        case let .approval(approval):
            try await pauseForPerson(approval.id, message: approval.message, fallback: ApprovalBlock.defaultMessage)
        case let .input(input):
            try await pauseForPerson(input.id, message: input.message, fallback: InputBlock.defaultMessage)
        case let .message(message):
            return try await runMessage(message)
        case let .script(script):
            return try await runStep(script.id, outputVar: script.outputVar) { try await self.scriptOutput(script) }
        case let .http(http):
            return try await runStep(http.id, outputVar: http.outputVar) { try await self.httpOutput(http) }
        case let .file(file):
            return try await runStep(file.id, outputVar: file.outputVar) { try await self.fileOutput(file) }
        }
    }

    /// Records why dispatching stopped, as the catch of `dispatchLoop` does: a pause keeps the paused
    /// state, a Stop interrupts every unfinished block, a failure fails the block and the run.
    private func settle(_ block: WorkflowBlock, stoppedBy error: any Error) async {
        switch stop(for: error) {
        case .paused:
            break
        case .interrupted:
            if run?.state.status != .interrupted {
                update { $0.applyInterrupted(at: nowMs) }
            }
        case let .failed(reason):
            update { $0.applyBlockCrashed(blockID: block.id, reason: reason, at: nowMs) }
        }
        await commit()
    }

    /// What `error` means for the run. A Stop wins over any failure it caused (a start or step cut short),
    /// but not over a pause.
    private func stop(for error: any Error) -> WorkflowEngineStop {
        let known = error as? WorkflowEngineStop
        if known == .paused { return .paused }
        if Task.isCancelled || error is CancellationError { return .interrupted }
        return known ?? .failed(failureReason(error))
    }

    /// After a loop evaluator's success (a request for another iteration), sends the blocks from its
    /// target through itself back to pending, unless it reported LOOP_DONE or used its last iteration,
    /// as `maybeIterateLoop` does. Each evaluation adds one session to the loop block, so its session
    /// count is the number of iterations run.
    private func iterateLoopIfNeeded(after block: WorkflowBlock, completion: BlockCompletion) async {
        guard case let .loop(loop) = block, completion == .success, !Task.isCancelled,
              let state = run?.state, let evaluator = state.blockRun(loop.id),
              evaluator.status == .done, evaluator.sessions.count < loop.maxIterations
        else { return }
        let range = state.workflowSnapshot.blocksInLoop(loop)
        guard !range.isEmpty else { return }
        update { $0.resetBlocksForLoopIteration(range) }
        await commit()
    }
}
