extension WorkflowEngine {
    /// A parallel block, as `runParallelBlock` does: every worker's turn starts, each worker's turns are
    /// judged on their own, and once all are accepted a merger combines their results.
    ///
    /// A worker naming an agent runs in that agent's conversation, or in a numbered copy of it when
    /// several workers of the block share the agent. The first worker to fail cancels its siblings, and
    /// the block fails with that worker's reason.
    func runParallel(_ block: ParallelBlock) async throws -> BlockCompletion {
        var starts: [ParallelWorkerStart] = []
        for worker in block.workers {
            try ensureNotStopped()
            let state = try activeRun().state
            let prompt = state.promptWithUpstream(for: block.id, prompt: try interpolation().interpolate(worker.prompt, resolvesBareVariables: true))
            let previous = state.blockRun(block.id)?.parallel?.workerRuns.first { $0.workerBlockID == worker.id }?.sessions.last
            let plan: StepSession
            if let turn = try agentTurn(
                worker.agentID,
                copy: block.agentInstance(ofWorker: worker.id)?.copy,
                prompt: prompt,
                startsFresh: worker.restartEachIteration && previous != nil
            ) {
                plan = .agent(turn)
            } else {
                plan = .own(try sessionRequest(
                    blockID: block.id,
                    prompt: prompt,
                    settings: inlineSettings(model: worker.model, effort: worker.effort),
                    resuming: worker.restartEachIteration ? nil : previous?.sessionID,
                    title: "\(block.name): \(worker.name)"
                ))
            }
            let (session, since) = try await openTurn(WorkflowSessionKey(blockID: block.id, slot: .worker(worker.id)), plan)
            let isAgent: Bool
            if case .agent = plan { isAgent = true } else { isAgent = false }
            starts.append(ParallelWorkerStart(worker: worker, session: session, since: since, goal: prompt, isAgent: isAgent))
        }

        let firstStop = await withTaskGroup(of: WorkflowEngineStop?.self) { group in
            for start in starts {
                group.addTask { await self.parallelWorkerStop(block, start) }
            }
            for await outcome in group where outcome != nil {
                group.cancelAll()
                return outcome
            }
            return nil
        }
        try ensureNotStopped()
        if let firstStop {
            for worker in block.workers {
                await release(WorkflowSessionKey(blockID: block.id, slot: .worker(worker.id)))
            }
            throw firstStop
        }
        return try await runMerger(of: block)
    }

    /// The merger: a watched session given every worker's result and the interpolated merger goal, in
    /// the merger agent's conversation when the block names one.
    private func runMerger(of block: ParallelBlock) async throws -> BlockCompletion {
        let results = try activeRun().state.blockRun(block.id).map(block.workerResults(in:)) ?? [:]
        let goal = try interpolation().interpolate(block.mergerGoal, resolvesBareVariables: true)
        let prompt = block.mergerPrompt(workerResults: results, interpolatedGoal: goal)
        let key = WorkflowSessionKey(blockID: block.id, slot: .merger)
        let plan = try stepSession(
            blockID: block.id,
            prompt: prompt,
            agentID: block.mergerAgentID,
            settings: inlineSettings(model: block.mergerModel, effort: .orchestration),
            title: "\(block.name): merger"
        )
        let (session, since) = try await openTurn(key, plan)
        let completion = try await judgeTurns(of: session, key: key, goal: prompt, since: since, title: block.name)
        await release(key)
        return completion
    }

    /// Drives one worker's turns and returns what stopped it, nil once the judge accepted it.
    private func parallelWorkerStop(_ block: ParallelBlock, _ start: ParallelWorkerStart) async -> WorkflowEngineStop? {
        do {
            try await driveParallelWorker(block, start)
            return nil
        } catch let stop as WorkflowEngineStop {
            return stop
        } catch {
            return .failed(failureReason(error))
        }
    }

    /// One worker's turns, as `runParallelWorkerLoop` does, up to ``maxParallelWorkerTurns`` judged turns,
    /// each judged against the prompt the worker was sent.
    ///
    /// A worker of its own is killed after each turn and, when judged needs-input, resumed with a bare
    /// `--resume` so the person answers in it. An agent's conversation stays open instead: the worker
    /// waits for its next turn end, and once accepted it goes idle for a later step, or is closed at
    /// once when no later step (nor the block's merger) needs it.
    private func driveParallelWorker(_ block: ParallelBlock, _ start: ParallelWorkerStart) async throws {
        let key = WorkflowSessionKey(blockID: block.id, slot: .worker(start.worker.id))
        var session = start.session
        var since = start.since
        var lastAnswer = ""
        for turn in 1...Self.maxParallelWorkerTurns {
            let answer = try await recordTurn(of: session, key: key, since: since, unattended: false)
            if !answer.isEmpty { lastAnswer = answer }
            let previous = (sessionID: session.sessionID, transcriptPath: session.transcriptPath)
            if !start.isAgent { await release(key) }
            let judgement = try await judge(goal: start.goal, transcriptPath: previous.transcriptPath, blockID: block.id, title: block.name)
            update { $0.applySessionDecision(key, decision: judgement.decision, at: nowMs) }
            await commit()
            switch judgement.decision {
            case .success, .loopDone:
                if start.isAgent {
                    await release(key)
                    await releaseAgentsNoLongerNeeded(keeping: Set(block.mergerAgentID.map { [WorkflowAgentInstance(agentID: $0)] } ?? []))
                }
                return
            case let .failed(reason):
                throw WorkflowEngineStop.failed(reason)
            case .needsInput:
                break
            }
            guard turn < Self.maxParallelWorkerTurns else { break }
            if start.isAgent {
                since = now()
                continue
            }
            let request = try sessionRequest(
                blockID: block.id,
                prompt: "",
                settings: inlineSettings(model: start.worker.model, effort: start.worker.effort),
                resuming: previous.sessionID,
                title: "\(block.name): \(start.worker.name)"
            )
            session = try await startSession(key, request)
            since = now()
        }
        let tail = lastAnswer.isEmpty ? "" : " Last output: \(lastAnswer)"
        throw await crash(key, reason: "Parallel worker did not converge after \(Self.maxParallelWorkerTurns) turns.\(tail)")
    }
}
