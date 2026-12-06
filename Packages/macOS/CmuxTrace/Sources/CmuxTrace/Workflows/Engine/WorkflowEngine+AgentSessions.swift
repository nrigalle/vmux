import Foundation

extension WorkflowEngine {
    /// The turn a step naming agent `agentID` gives it, or nil when the step names none (it then runs
    /// its inline Claude settings).
    /// - Parameters:
    ///   - copy: Copy number when the step runs the agent several times at once.
    ///   - startsFresh: Start a new conversation instead of continuing the agent's.
    func agentTurn(_ agentID: String?, copy: Int? = nil, prompt: String, startsFresh: Bool = false) throws -> AgentTurn? {
        try agentID.map { try agentTurn(for: $0, copy: copy, prompt: prompt, startsFresh: startsFresh) }
    }

    /// The turn a step gives agent `agentID`; validation guarantees the agent exists, so a missing one
    /// (a hand-edited run file) fails the step.
    func agentTurn(for agentID: String, copy: Int? = nil, prompt: String, startsFresh: Bool = false) throws -> AgentTurn {
        guard let agent = try activeRun().state.workflowSnapshot.agent(withID: agentID) else {
            throw WorkflowEngineStop.failed("Agent \"\(agentID)\" does not exist.")
        }
        return AgentTurn(instance: WorkflowAgentInstance(agentID: agentID, copy: copy), agent: agent, prompt: prompt, startsFresh: startsFresh)
    }

    /// Gives `turn.prompt` to its agent conversation as the next turn of the step at `key`: pasted into
    /// the open session once the agent is idle, else resumed by id when the conversation has a session,
    /// else started. The session stays the agent's after the step.
    /// - Returns: The session and when the turn started (recorded before the prompt is sent).
    func openAgentTurn(_ key: WorkflowSessionKey, _ turn: AgentTurn) async throws -> (session: any WorkflowSession, since: Date) {
        if turn.startsFresh {
            await dropAgent(turn.instance)
        } else if run?.agents[turn.instance] != nil {
            try await awaitAgentIdle(turn, key: key)
            if let live = run?.agents[turn.instance]?.session {
                let since = now()
                do {
                    try await live.send(turn.prompt)
                    try ensureNotStopped()
                    run?.agents[turn.instance]?.turnSince = since
                    run?.agentSteps[key] = turn.instance
                    update { $0.applySessionSpawned(key, sessionID: live.sessionID, promptSent: turn.prompt, at: nowMs) }
                    await commit()
                    return (live, since)
                } catch let stop as WorkflowEngineStop {
                    throw stop
                } catch {
                    // A session that no longer takes text is closed, then resumed by id below.
                    try ensureNotStopped()
                    await dropAgent(turn.instance)
                }
            }
        }
        let resumeSessionID = turn.startsFresh ? nil : run?.state.agentSessions[turn.instance]?.sessionID
        let request = try sessionRequest(
            blockID: key.blockID,
            prompt: turn.prompt,
            settings: .agent(turn.agent, defaultMode: permissionMode),
            resuming: resumeSessionID,
            title: turn.title
        )
        let since = now()
        let session = try await launchSession(key, request)
        guard !Task.isCancelled else {
            await session.dispose()
            throw WorkflowEngineStop.interrupted
        }
        run?.agents[turn.instance] = LiveAgentSession(session: session, turnSince: since)
        run?.agentSteps[key] = turn.instance
        update { state in
            state.applyAgentSessionStarted(turn.instance, sessionID: session.sessionID, provider: turn.agent.provider)
            state.applySessionSpawned(key, sessionID: session.sessionID, promptSent: turn.prompt, at: nowMs)
        }
        await commit()
        return (session, since)
    }

    /// Waits until the agent finishes a turn it still works on (after a message that did not wait for
    /// its reply). While the agent waits on a person, the step at `key` shows it; a session that broke is
    /// closed, so the step resumes the conversation by id.
    func awaitAgentIdle(_ turn: AgentTurn, key: WorkflowSessionKey) async throws {
        var waitedOnPerson = false
        while let live = run?.agents[turn.instance], let since = live.turnSince {
            let end = await live.session.waitForTurnEnd(since: since)
            if end == .aborted { throw WorkflowEngineStop.interrupted }
            try ensureNotStopped()
            switch end {
            case .stopped:
                run?.agents[turn.instance]?.turnSince = nil
            case .needsInput:
                run?.agents[turn.instance]?.turnSince = now()
                waitedOnPerson = true
                update { $0.applySessionDecision(key, decision: .needsInput(reason: Self.waitingReason(turn.title)), at: nowMs) }
                await commit()
            case .processExited, .terminalClosed, .aborted:
                await dropAgent(turn.instance)
            }
        }
        guard waitedOnPerson else { return }
        update { $0.applySessionResumed(key) }
        await commit()
    }

    /// Why a step waits while agent `title` waits on a person.
    static func waitingReason(_ title: String) -> String {
        "\(title) is waiting for you."
    }

    /// Closes an agent session; the conversation stays resumable by id.
    func dropAgent(_ instance: WorkflowAgentInstance) async {
        guard let live = run?.agents.removeValue(forKey: instance), let steps = run?.agentSteps else { return }
        run?.agentSteps = steps.filter { $0.value != instance }
        await live.session.dispose()
    }

    /// Closes the idle agent sessions that no step still to come can continue, nor any in `kept`: after
    /// each step an agent session stays open only while a later step, or a loop that can still jump
    /// back, needs it. A session a running step uses, or whose agent still works, is left alone.
    func releaseAgentsNoLongerNeeded(keeping kept: Set<WorkflowAgentInstance> = []) async {
        guard let current = run else { return }
        let needed = current.state.agentInstancesStillNeeded().union(kept)
        let inUse = Set(current.agentSteps.values)
        let unneeded = current.agents.filter { instance, live in
            live.turnSince == nil && !needed.contains(instance) && !inUse.contains(instance)
        }
        for instance in unneeded.keys {
            await dropAgent(instance)
        }
    }
}
