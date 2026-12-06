import Foundation

extension WorkflowEngine {
    /// A session request of the active run.
    /// - Parameters:
    ///   - settings: CLI, model, effort and permission mode of the session.
    ///   - resumeSessionID: Session to continue, nil for a new one.
    func sessionRequest(
        blockID: String,
        prompt: String,
        settings: SessionSettings,
        resuming resumeSessionID: String?,
        title: String
    ) throws -> WorkflowSessionRequest {
        let current = try activeRun()
        return WorkflowSessionRequest(
            runID: current.runID,
            blockID: blockID,
            workingDirectory: current.workingDirectory,
            provider: settings.provider,
            prompt: prompt,
            model: settings.model,
            effort: settings.effort,
            permissionMode: settings.permissionMode,
            resumeSessionID: resumeSessionID,
            title: title
        )
    }

    /// A step's inline settings: Claude with the engine's permission mode.
    func inlineSettings(model: ModelChoice, effort: EffortLevel) -> SessionSettings {
        .claude(model: model, effort: effort, permissionMode: permissionMode)
    }

    /// Who judges the step at `blockID`: an evaluator or loop block's evaluator agent, else the workflow's
    /// judge agent, else Claude's judge model.
    func judgeSettings(forBlock blockID: String) throws -> SessionSettings {
        let workflow = try activeRun().state.workflowSnapshot
        var agentID = workflow.judgeAgentID
        switch workflow.block(withID: blockID) {
        case let .evaluator(block)?: agentID = block.evaluatorAgentID ?? agentID
        case let .loop(block)?: agentID = block.evaluatorAgentID ?? agentID
        default: break
        }
        guard let agent = agentID.flatMap(workflow.agent(withID:)) else {
            return inlineSettings(model: .judge, effort: .orchestration)
        }
        return .agent(agent, defaultMode: permissionMode)
    }

    /// Opens the turn of the step at `key`: a session of its own, or the next turn of an agent
    /// conversation (see ``openAgentTurn(_:_:)``).
    /// - Returns: The session and when the turn started, the point its end is awaited from.
    func openTurn(_ key: WorkflowSessionKey, _ plan: StepSession) async throws -> (session: any WorkflowSession, since: Date) {
        switch plan {
        case let .own(request):
            let since = now()
            return (try await startSession(key, request), since)
        case let .agent(turn):
            return try await openAgentTurn(key, turn)
        }
    }

    /// Starts (or resumes) a session the step at `key` owns and records it, as `spawnTracked` does.
    func startSession(_ key: WorkflowSessionKey, _ request: WorkflowSessionRequest) async throws -> any WorkflowSession {
        let session = try await launchSession(key, request)
        try await adopt(session, as: key, promptSent: request.prompt)
        return session
    }

    /// Asks the runner for a session. A start that fails fails the owner of `key`; one cut short by Stop
    /// interrupts the run instead.
    func launchSession(_ key: WorkflowSessionKey, _ request: WorkflowSessionRequest) async throws -> any WorkflowSession {
        try ensureNotStopped()
        do {
            return try await sessionRunner.start(request)
        } catch {
            try ensureNotStopped()
            throw await crash(key, reason: failureReason(error))
        }
    }

    /// Tracks a session the step owns and records it on the state. One that started as Stop hit is
    /// ended at once, so no session outlives its run.
    func adopt(_ session: any WorkflowSession, as key: WorkflowSessionKey, promptSent: String) async throws {
        guard !Task.isCancelled else {
            await session.dispose()
            throw WorkflowEngineStop.interrupted
        }
        run?.sessions[key] = session
        update { $0.applySessionSpawned(key, sessionID: session.sessionID, promptSent: promptSent, at: nowMs) }
        await commit()
    }

    /// Fails the owner of `key` with `reason`, saves it, and returns the stop to throw.
    func crash(_ key: WorkflowSessionKey, reason: String) async -> WorkflowEngineStop {
        update { $0.applySessionCrashed(key, reason: reason, at: nowMs) }
        await commit()
        return .failed(reason)
    }

    /// The step at `key` is done with its session: one it owns is ended (workers are killed between steps
    /// and resumed by id when a later turn needs them), an agent's goes idle and stays with the agent.
    func release(_ key: WorkflowSessionKey) async {
        if let instance = run?.agentSteps.removeValue(forKey: key) {
            run?.agents[instance]?.turnSince = nil
            return
        }
        guard let session = run?.sessions.removeValue(forKey: key) else { return }
        await session.dispose()
    }

    /// Waits for the session's turn to end after `since` and records its last answer, returned.
    ///
    /// A process exit or a closed terminal fails the owner. A permission prompt fails an `unattended`
    /// turn, the way Claude Trace fails single turns; in a watched session it counts as a turn end and
    /// the judge decides, which keeps the session alive when it waits on a person.
    func recordTurn(of session: any WorkflowSession, key: WorkflowSessionKey, since: Date, unattended: Bool) async throws -> String {
        let end = await session.waitForTurnEnd(since: since)
        if end == .aborted { throw WorkflowEngineStop.interrupted }
        try ensureNotStopped()
        if let reason = end.crashReason { throw await crash(key, reason: reason) }
        if unattended, end == .needsInput { throw await crash(key, reason: Self.unattendedPermissionReason) }
        update { $0.applySessionStopped(key, at: nowMs) }
        let answer = await session.lastAssistantText()
        try ensureNotStopped()
        if !answer.isEmpty { update { $0.applySessionOutput(key, output: answer) } }
        await commit()
        return answer
    }

    /// Asks a fresh judge session whether the turn in `transcriptPath` reached `goal`, with the judge
    /// settings of the step at `blockID`. A Stop while it judges interrupts the run, whatever it answered.
    func judge(goal: String, transcriptPath: String, blockID: String, title: String) async throws -> WorkflowJudgement {
        // The runner writes the judge's prompt from the goal and the transcript, so the request only
        // says where and with which CLI and model the judge runs.
        let request = try sessionRequest(blockID: blockID, prompt: "", settings: judgeSettings(forBlock: blockID), resuming: nil, title: "Judge: \(title)")
        let judgement = await sessionRunner.judge(goal: goal, transcriptPath: transcriptPath, request: request)
        try ensureNotStopped()
        return judgement
    }

    /// Watches a session turn after turn, judging each, as `runPatientSession` does: success or loop done
    /// ends it, a failure fails its owner, needs-input leaves the owner stuck (the run paused) and waits
    /// for the same session's next turn.
    func judgeTurns(of session: any WorkflowSession, key: WorkflowSessionKey, goal: String, since start: Date, title: String) async throws -> BlockCompletion {
        var since = start
        while true {
            _ = try await recordTurn(of: session, key: key, since: since, unattended: false)
            let judgement = try await judge(goal: goal, transcriptPath: session.transcriptPath, blockID: key.blockID, title: title)
            update { $0.applySessionDecision(key, decision: judgement.decision, at: nowMs) }
            await commit()
            switch judgement.decision {
            case .success: return .success
            case .loopDone: return .loopDone
            case let .failed(reason): throw WorkflowEngineStop.failed(reason)
            case .needsInput: since = now()
            }
        }
    }

    /// One unattended turn, as `runSingleTurn` does; the session stays with the step until released.
    /// - Returns: The turn's last answer and the session's transcript.
    func runSingleTurn(_ key: WorkflowSessionKey, _ plan: StepSession) async throws -> (answer: String, transcriptPath: String) {
        let (session, since) = try await openTurn(key, plan)
        let answer = try await recordTurn(of: session, key: key, since: since, unattended: true)
        return (answer, session.transcriptPath)
    }
}
