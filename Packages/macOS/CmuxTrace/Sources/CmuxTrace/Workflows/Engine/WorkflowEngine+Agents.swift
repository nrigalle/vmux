extension WorkflowEngine {
    /// A worker: one watched session given its task and what earlier blocks produced, in its agent's
    /// conversation when it names one. Across loop iterations it continues its conversation unless it
    /// restarts each iteration.
    func runWorker(_ worker: WorkerBlock) async throws -> BlockCompletion {
        try await runWatchedBlock(
            blockID: worker.id,
            title: worker.name,
            task: worker.prompt,
            agentID: worker.agentID,
            settings: inlineSettings(model: worker.model, effort: worker.effort),
            restartsEachIteration: worker.restartEachIteration
        )
    }

    /// A loop evaluator: a watched session that answers SUCCESS for another iteration or LOOP_DONE.
    func runLoopEvaluator(_ loop: LoopBlock) async throws -> BlockCompletion {
        try await runWatchedBlock(
            blockID: loop.id,
            title: loop.name,
            task: loop.evaluatorPrompt,
            agentID: loop.evaluatorAgentID,
            settings: inlineSettings(model: loop.evaluatorModel, effort: .orchestration),
            restartsEachIteration: false
        )
    }

    /// One unattended turn whose answer becomes the output; not judged.
    func runLLM(_ llm: LLMBlock) async throws -> BlockCompletion {
        let key = WorkflowSessionKey(blockID: llm.id, slot: .main)
        let prompt = try interpolation().interpolate(llm.prompt, resolvesBareVariables: true)
        let plan = try stepSession(
            blockID: llm.id,
            prompt: prompt,
            agentID: llm.agentID,
            settings: inlineSettings(model: llm.model, effort: llm.effort),
            title: llm.name
        )
        let turn = try await runSingleTurn(key, plan)
        await release(key)
        try ensureNotStopped()
        finishStep(llm.id, output: turn.answer, outputVar: llm.outputVar)
        await commit()
        return .success
    }

    /// A gate: one unattended turn checks the goal, then one judgement passes the run (its summary is the
    /// output) or fails it with `Evaluation failed: reason`.
    func runEvaluator(_ evaluator: EvaluatorBlock) async throws -> BlockCompletion {
        let key = WorkflowSessionKey(blockID: evaluator.id, slot: .main)
        let goal = try interpolation().interpolate(evaluator.goal, resolvesBareVariables: true)
        let plan = try stepSession(
            blockID: evaluator.id,
            prompt: goal,
            agentID: evaluator.evaluatorAgentID,
            settings: inlineSettings(model: evaluator.evaluatorModel, effort: .orchestration),
            title: evaluator.name
        )
        let turn = try await runSingleTurn(key, plan)
        let judgement = try await judge(goal: goal, transcriptPath: turn.transcriptPath, blockID: evaluator.id, title: evaluator.name)
        await release(key)
        try ensureNotStopped()
        switch judgement.decision {
        case let .success(summary), let .loopDone(summary):
            update { $0.applyStepDone(blockID: evaluator.id, output: summary, at: nowMs) }
            await commit()
            return .success
        case let .failed(reason), let .needsInput(reason):
            let failure = "Evaluation failed: \(reason)"
            update { $0.applyStepFailed(blockID: evaluator.id, reason: failure, at: nowMs) }
            await commit()
            throw WorkflowEngineStop.failed(failure)
        }
    }

    /// Combines a list variable: joined in concat mode, or by a watched session given the goal and the list.
    func runReduce(_ reduce: ReduceBlock) async throws -> BlockCompletion {
        await startStep(reduce.id)
        let input = try activeRun().state.variables[reduce.inputVar] ?? ""
        let output: String
        switch reduce.mode {
        case .concat:
            output = reduce.concatenated(input)
        case .llm:
            let key = WorkflowSessionKey(blockID: reduce.id, slot: .main)
            let goal = try interpolation().interpolate(reduce.mergerGoal, resolvesBareVariables: true)
            let prompt = reduce.sessionPrompt(interpolatedGoal: goal, input: input)
            let plan = try stepSession(
                blockID: reduce.id,
                prompt: prompt,
                agentID: reduce.mergerAgentID,
                settings: inlineSettings(model: reduce.mergerModel, effort: .orchestration),
                title: reduce.name
            )
            let (session, since) = try await openTurn(key, plan)
            _ = try await judgeTurns(of: session, key: key, goal: prompt, since: since, title: reduce.name)
            await release(key)
            try ensureNotStopped()
            // The combined value is what the session answered (its judged summary when it wrote no text);
            // Claude Trace kept the judge's one-line summary, which is a verdict rather than the result.
            output = try activeRun().state.blockRun(reduce.id)?.latestSession?.outputText ?? ""
        }
        finishStep(reduce.id, output: output, outputVar: reduce.outputVar)
        await commit()
        return .success
    }

    /// Where a step's turn runs: the named agent's conversation, else a new session of its own with its
    /// inline settings.
    /// - Parameters:
    ///   - resumeSessionID: Session of its own to resume, for a worker continuing across iterations.
    ///   - startsFresh: For an agent, start a new conversation instead of continuing its own.
    func stepSession(
        blockID: String,
        prompt: String,
        agentID: String?,
        settings: SessionSettings,
        title: String,
        resuming resumeSessionID: String? = nil,
        startsFresh: Bool = false
    ) throws -> StepSession {
        if let turn = try agentTurn(agentID, prompt: prompt, startsFresh: startsFresh) {
            return .agent(turn)
        }
        return .own(try sessionRequest(blockID: blockID, prompt: prompt, settings: settings, resuming: resumeSessionID, title: title))
    }

    /// A worker or loop evaluator, as `runLinearBlock` does: its task gets the run's values and earlier
    /// blocks' results, then one session is watched until the judge accepts a turn.
    private func runWatchedBlock(
        blockID: String,
        title: String,
        task: String,
        agentID: String?,
        settings: SessionSettings,
        restartsEachIteration: Bool
    ) async throws -> BlockCompletion {
        let state = try activeRun().state
        let prompt = state.promptWithUpstream(for: blockID, prompt: try interpolation().interpolate(task, resolvesBareVariables: true))
        let previous = state.blockRun(blockID)?.latestSession?.sessionID
        let key = WorkflowSessionKey(blockID: blockID, slot: .main)
        let plan = try stepSession(
            blockID: blockID,
            prompt: prompt,
            agentID: agentID,
            settings: settings,
            title: title,
            resuming: restartsEachIteration ? nil : previous,
            startsFresh: restartsEachIteration && previous != nil
        )
        let (session, since) = try await openTurn(key, plan)
        let completion = try await judgeTurns(of: session, key: key, goal: prompt, since: since, title: title)
        await release(key)
        return completion
    }
}
