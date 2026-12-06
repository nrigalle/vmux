import Foundation

extension WorkflowEngine {
    /// A message step: the interpolated text becomes the target agent's next turn, following the agent
    /// rules of ``openAgentTurn(_:_:)``.
    ///
    /// Without waiting, the step ends as soon as the text is sent, with an empty output, and the agent
    /// keeps working while the run goes on. Waiting, its output is the reply: judged against the goal
    /// like a patient session when there is one, else taken as the first finished turn.
    func runMessage(_ message: MessageBlock) async throws -> BlockCompletion {
        let key = WorkflowSessionKey(blockID: message.id, slot: .main)
        let context = try interpolation()
        let turn = try agentTurn(for: message.targetAgentID, prompt: context.interpolate(message.text, resolvesBareVariables: true))
        let (session, since) = try await openAgentTurn(key, turn)
        guard message.waitsForReply else {
            // The agent stays busy with the message; a later step using it first waits for this turn.
            run?.agentSteps[key] = nil
            update { $0.applySessionStopped(key, at: nowMs) }
            finishStep(message.id, output: "", outputVar: message.outputVar)
            await commit()
            return .success
        }
        let reply: String
        if let goal = message.goal {
            _ = try await judgeTurns(
                of: session,
                key: key,
                goal: context.interpolate(goal, resolvesBareVariables: true),
                since: since,
                title: message.name
            )
            reply = try activeRun().state.blockRun(message.id)?.latestSession?.workerOutput ?? ""
        } else {
            reply = try await awaitReply(of: session, key: key, since: since, agentTitle: turn.title)
        }
        await release(key)
        try ensureNotStopped()
        finishStep(message.id, output: reply, outputVar: message.outputVar)
        await commit()
        return .success
    }

    /// The reply of a message without a goal: the first turn that finishes. A turn that stops on a
    /// person leaves the step stuck until the agent's next turn end, as patient sessions do.
    private func awaitReply(of session: any WorkflowSession, key: WorkflowSessionKey, since start: Date, agentTitle: String) async throws -> String {
        var since = start
        while true {
            let end = await session.waitForTurnEnd(since: since)
            if end == .aborted { throw WorkflowEngineStop.interrupted }
            try ensureNotStopped()
            if let reason = end.crashReason { throw await crash(key, reason: reason) }
            guard end == .stopped else {
                update { $0.applySessionDecision(key, decision: .needsInput(reason: Self.waitingReason(agentTitle)), at: nowMs) }
                await commit()
                since = now()
                continue
            }
            update { $0.applySessionStopped(key, at: nowMs) }
            let reply = await session.lastAssistantText()
            try ensureNotStopped()
            update { state in
                if !reply.isEmpty { state.applySessionOutput(key, output: reply) }
                // Accepted without a judge; a success also ends a pause the wait may have caused.
                state.applySessionDecision(key, decision: .success(summary: reply), at: nowMs)
            }
            await commit()
            return reply
        }
    }
}
