import Foundation

extension WorkflowEngine {
    /// A map block, as `runMapBlockIn` does: one unattended turn per item, one item after the other, in
    /// a session per item or as successive turns of the map's agent; the answers, joined with newlines
    /// in list order, are the output.
    func runMap(_ map: MapBlock) async throws -> BlockCompletion {
        await startStep(map.id)
        let items = try await listItems(map.listVar)
        let key = WorkflowSessionKey(blockID: map.id, slot: .main)
        var answers: [String] = []
        for (index, item) in items.enumerated() {
            try ensureNotStopped()
            let prompt = try interpolation(binding: (map.itemVar, item)).interpolate(map.prompt, resolvesBareVariables: true)
            let plan = try stepSession(
                blockID: map.id,
                prompt: prompt,
                agentID: map.agentID,
                settings: inlineSettings(model: map.model, effort: map.effort),
                title: "\(map.name): item \(index + 1)"
            )
            let turn = try await runSingleTurn(key, plan)
            await release(key)
            answers.append(turn.answer)
        }
        try ensureNotStopped()
        finishStep(map.id, output: answers.joined(separator: "\n"), outputVar: map.outputVar)
        await commit()
        return .success
    }

    /// A pool block, as `runPoolBlockIn` does: up to `concurrency` drains share the list, each taking the
    /// next item when free. Every item's turn is judged, one judgement at a time; answers keep list order.
    ///
    /// Items judged anything but a success fail the block once the whole list is drained, in one reason
    /// naming each. A session that cannot start stops the other drains and fails the block at once.
    /// With an agent, each drain is a lane whose conversation takes that lane's items in turn (see
    /// ``PoolBlock/agentInstance(lane:)``).
    func runPool(_ pool: PoolBlock) async throws -> BlockCompletion {
        await startStep(pool.id)
        let items = try await listItems(pool.listVar)
        run?.pool = PoolProgress(itemCount: items.count)
        let drains = min(PoolBlock.clampedConcurrency(Double(pool.concurrency)), items.count)
        let firstStop = await withTaskGroup(of: WorkflowEngineStop?.self) { group in
            for lane in 0..<drains {
                group.addTask { await self.drainStop(pool, items: items, lane: lane + 1) }
            }
            for await outcome in group where outcome != nil {
                group.cancelAll()
                return outcome
            }
            return nil
        }
        let progress = run?.pool
        run?.pool = nil
        await releasePoolSessions(pool.id)
        try ensureNotStopped()
        if let firstStop { throw firstStop }
        guard let progress else { throw WorkflowEngineStop.interrupted }
        guard progress.failures.isEmpty else {
            throw WorkflowEngineStop.failed(PoolBlock.failureSummary(failures: progress.failures, itemCount: items.count))
        }
        finishStep(pool.id, output: progress.answers.joined(separator: "\n"), outputVar: pool.outputVar)
        await commit()
        return .success
    }

    /// The items of a map or pool list: a template, a run variable, or a file of the run folder read
    /// through the step runner, one item per non-blank line.
    /// - Throws: ``WorkflowListSource/TooManyItems`` past the item limit, or the file read's error.
    private func listItems(_ listVar: String) async throws -> [String] {
        let current = try activeRun()
        let text: String
        switch WorkflowListSource(listVar: listVar, variables: current.state.variables) {
        case let .template(template):
            text = try interpolation().interpolate(template, resolvesBareVariables: true)
        case let .variable(name):
            text = current.state.variables[name] ?? ""
        case let .workspaceFile(path):
            text = try await stepRunner.readFile(path, root: current.workingDirectory)
        }
        return try WorkflowListSource.items(from: text)
    }

    /// One of a pool's drains, lane `lane` from 1: runs the next unclaimed item until none is left, then
    /// returns nil; returns what stopped it early otherwise.
    private func drainStop(_ pool: PoolBlock, items: [String], lane: Int) async -> WorkflowEngineStop? {
        do {
            try ensureNotStopped()
            while let index = run?.pool?.claimNextItem() {
                let answer = try await runPoolItem(pool, index: index, item: items[index], lane: lane)
                run?.pool?.record(answer: answer, at: index)
                try ensureNotStopped()
            }
            return nil
        } catch let stop as WorkflowEngineStop {
            return stop
        } catch {
            return .failed(failureReason(error))
        }
    }

    /// One pool item: an unattended turn given the item, then a verdict (judged for a finished turn), as
    /// `runPoolItem` does. A verdict other than success is noted for the block's failure.
    ///
    /// Without an agent the turn is a fresh session, ended once it answered. In an agent lane it is the
    /// lane conversation's next turn; the session stays open for the lane's next item after a finished
    /// turn, and is closed (resumed by id for the next item) after any other end.
    /// - Returns: The item's answer.
    private func runPoolItem(_ pool: PoolBlock, index: Int, item: String, lane: Int) async throws -> String {
        let key = WorkflowSessionKey(blockID: pool.id, slot: .poolItem(index))
        let prompt = try interpolation(binding: (pool.itemVar, item)).interpolate(pool.prompt, resolvesBareVariables: true)
        let laneInstance = pool.agentInstance(lane: lane)
        let session: any WorkflowSession
        let since: Date
        if let turn = try agentTurn(pool.agentID, copy: laneInstance?.copy, prompt: prompt) {
            (session, since) = try await openAgentTurn(key, turn)
        } else {
            let request = try sessionRequest(
                blockID: pool.id,
                prompt: prompt,
                settings: inlineSettings(model: pool.model, effort: pool.effort),
                resuming: nil,
                title: "\(pool.name): item \(index + 1)"
            )
            since = now()
            do {
                session = try await sessionRunner.start(request)
            } catch {
                try ensureNotStopped()
                throw WorkflowEngineStop.failed(failureReason(error))
            }
            try await adopt(session, as: key, promptSent: prompt)
        }
        let end = await session.waitForTurnEnd(since: since)
        if end == .aborted {
            await release(key)
            throw WorkflowEngineStop.interrupted
        }
        try ensureNotStopped()
        let answer = await session.lastAssistantText()
        try ensureNotStopped()
        update { $0.applyBlockSessionFinished(blockID: pool.id, sessionID: session.sessionID, output: answer, at: nowMs) }
        await commit()
        if let laneInstance, end != .stopped {
            await dropAgent(laneInstance)
        } else {
            await release(key)
        }
        let verdict: SessionVerdict
        if let unjudged = end.unjudgedPoolVerdict {
            verdict = unjudged
        } else {
            verdict = try await judgePoolItem(pool, goal: prompt, transcriptPath: session.transcriptPath)
        }
        try ensureNotStopped()
        if verdict.kind != .success { run?.pool?.recordFailure(at: index, reason: verdict.detail) }
        update { $0.applyBlockSessionVerdict(blockID: pool.id, sessionID: session.sessionID, verdict: verdict) }
        await commit()
        return answer
    }

    /// Judges one pool item once every earlier item's judgement is over, and records the judge session
    /// on the block for the UI.
    private func judgePoolItem(_ pool: PoolBlock, goal: String, transcriptPath: String) async throws -> SessionVerdict {
        await takeJudgeTurn()
        defer { handOverJudgeTurn() }
        try ensureNotStopped()
        let judgement = try await judge(goal: goal, transcriptPath: transcriptPath, blockID: pool.id, title: pool.name)
        if let sessionID = judgement.sessionID {
            update { $0.applyPoolOrchestrator(blockID: pool.id, sessionID: sessionID) }
            await commit()
        }
        return SessionVerdict(judging: judgement.decision)
    }

    /// Returns once the caller holds the pool's judge turn.
    private func takeJudgeTurn() async {
        guard let isFree = run?.pool?.judgeTurns.takeIfFree(), !isFree else { return }
        await withCheckedContinuation { waiter in
            run?.pool?.judgeTurns.enqueue(waiter)
        }
    }

    /// Hands the judge turn to the next waiting item, or frees it.
    private func handOverJudgeTurn() {
        run?.pool?.judgeTurns.handOver()?.resume()
    }

    /// Releases the item sessions of `blockID` still tracked, those of items cut short by a failure or a
    /// Stop: sessions of their own end, agent lanes go idle.
    private func releasePoolSessions(_ blockID: String) async {
        guard let current = run else { return }
        let keys = (Array(current.sessions.keys) + Array(current.agentSteps.keys)).filter { $0.blockID == blockID && $0.isPoolItem }
        for key in keys {
            await release(key)
        }
    }
}
