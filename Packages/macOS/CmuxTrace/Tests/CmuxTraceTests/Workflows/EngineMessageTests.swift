import Testing
@testable import CmuxTrace

@Suite("Engine messages", .timeLimit(.minutes(1)))
@MainActor
struct EngineMessageTests {
    private let planner = Fixtures.planner

    private func plan() -> WorkflowBlock {
        Fixtures.agentWorker("plan", "Plan", prompt: "Plan", agent: planner)
    }

    private func message(_ id: String = "ask", text: String = "Status of ${vars.ticket}?", waits: Bool = true, goal: String? = nil) -> WorkflowBlock {
        .message(MessageBlock(id: id, name: "Ask", targetAgentID: "planner", text: text, waitsForReply: waits, goal: goal, outputVar: "status"))
    }

    @Test func aMessageWaitsForTheAgentsReply() async throws {
        let harness = try EngineHarness()
        harness.sessions.replies = { _, _ in [.answer("All green")] }
        let final = try await harness.run([plan(), message()], variables: ["ticket": "API-9"], agents: [planner])

        #expect(final.status == .completed)
        #expect(harness.sessions.sessions.first?.sent == ["Status of API-9?"])
        #expect(harness.sessions.requests.count == 1)
        #expect(final.blocks[1].output == "All green")
        #expect(final.variables["status"] == "All green")
        #expect(final.blocks[1].sessions.map(\.sessionID) == ["s1"])
        // Only the plan step was judged: a message without a goal accepts any reply.
        #expect(harness.sessions.judgeCalls.map(\.goal) == ["Plan"])
    }

    @Test(arguments: [
        (OrchestratorDecision.success(summary: "Confirmed"), RunStatus.completed, "All green" as String?),
        (.failed(reason: "Not confirmed"), .failed, nil),
    ])
    func aMessageWithAGoalIsJudgedLikeAPatientSession(decision: OrchestratorDecision, status: RunStatus, output: String?) async throws {
        let harness = try EngineHarness()
        harness.sessions.replies = { _, _ in [.answer("All green")] }
        harness.sessions.verdict = { call in call.goal == "It confirms the tests" ? decision : .success(summary: "planned") }
        let final = try await harness.run(
            [plan(), message(goal: "It confirms the ${vars.check}")],
            variables: ["ticket": "API-9", "check": "tests"],
            agents: [planner]
        )

        #expect(final.status == status)
        #expect(harness.sessions.judgeCalls.map(\.goal) == ["Plan", "It confirms the tests"])
        #expect(harness.sessions.judgeCalls.last?.transcriptPath == "/transcripts/s1.jsonl")
        #expect(final.blocks[1].output == output)
        if case let .failed(reason) = decision {
            #expect(final.blocks[1].failureReason == reason)
        }
    }

    @Test func aMessageThatDoesNotWaitLeavesTheAgentWorkingUntilTheNextStepNeedsIt() async throws {
        let harness = try EngineHarness()
        harness.sessions.replies = { _, text in text == "Keep going" ? [] : [.answer("reviewed")] }
        let first = try await harness.start([
            plan(),
            message(text: "Keep going", waits: false),
            Fixtures.agentWorker("review", "Review", prompt: "Review", agent: planner),
        ], agents: [planner])
        let session = try #require(await firstSession(harness))
        await harness.until { session.isWaiting }

        // The message step is done and empty while the agent still works on it; the next step waits.
        let waiting = try await harness.saved(first.runID)
        #expect(waiting.blocks[1].status == .done)
        #expect(waiting.blocks[1].output == "")
        #expect(waiting.variables["status"] == "")
        #expect(waiting.blocks[2].status == .pending)
        #expect(session.sent == ["Keep going"])

        session.end(.answer("kept going"))
        await harness.engine.waitUntilIdle()
        let final = try await harness.saved(first.runID)
        #expect(final.status == .completed)
        #expect(session.sent.count == 2)
        #expect(session.sent.last?.hasSuffix("Review\n</your_task>") == true)
        #expect(harness.sessions.requests.count == 1)
    }

    @Test func aStepWaitingOnABusyAgentShowsWhenTheAgentNeedsAPerson() async throws {
        let harness = try EngineHarness()
        harness.sessions.replies = { _, text in text == "Keep going" ? [] : [.answer("reviewed")] }
        let first = try await harness.start([
            plan(),
            message(text: "Keep going", waits: false),
            Fixtures.agentWorker("review", "Review", prompt: "Review", agent: planner),
        ], agents: [planner])
        let session = try #require(await firstSession(harness))
        await harness.until { session.isWaiting }
        session.end(.ended(.needsInput))
        await harness.until { session.isWaiting && session.waits == 3 }

        let stuck = try await harness.saved(first.runID)
        #expect(stuck.status == .pausedNeedsInput)
        #expect(stuck.blocks[2].status == .stuck)
        #expect(stuck.blocks[2].stuckReason == "Planner is waiting for you.")
        #expect(session.sent == ["Keep going"])

        session.end(.answer("done now"))
        await harness.engine.waitUntilIdle()
        let final = try await harness.saved(first.runID)
        #expect(final.status == .completed)
        #expect(final.blocks[2].status == .done)
        #expect(final.blocks[2].stuckReason == nil)
        #expect(session.sent.count == 2)
    }

    @Test func aReplyThatStopsOnAPersonLeavesTheMessageStuckUntilTheNextTurnEnds() async throws {
        let harness = try EngineHarness()
        harness.sessions.replies = { _, _ in [.ended(.needsInput)] }
        let first = try await harness.start([plan(), message(text: "Deploy?")], agents: [planner])
        let session = try #require(await firstSession(harness))
        await harness.until { session.isWaiting && session.waits == 3 }

        let stuck = try await harness.saved(first.runID)
        #expect(stuck.status == .pausedNeedsInput)
        #expect(stuck.blocks[1].status == .stuck)
        #expect(stuck.blocks[1].stuckReason == "Planner is waiting for you.")

        session.end(.answer("Deployed"))
        await harness.engine.waitUntilIdle()
        let final = try await harness.saved(first.runID)
        #expect(final.status == .completed)
        #expect(final.blocks[1].output == "Deployed")
        #expect(harness.sessions.judgeCalls.count == 1)
    }

    @Test func aMessageToAnAgentThatNeverRanStartsIt() async throws {
        let harness = try EngineHarness()
        let final = try await harness.run([
            Fixtures.condition("skip", expression: "no", skipTo: "ask"),
            plan(),
            message(text: "Hello"),
        ], agents: [planner])

        #expect(final.status == .completed)
        #expect(final.blocks.map(\.status) == [.done, .skipped, .done])
        let request = try #require(harness.sessions.requests.first)
        #expect(harness.sessions.requests.count == 1)
        #expect(request.prompt == "Hello")
        #expect(request.title == "Planner")
        #expect(request.resumeSessionID == nil)
        #expect(final.blocks[2].output == "done")
    }

    /// The agent's first session, once the engine started it.
    private func firstSession(_ harness: EngineHarness) async -> ScriptedSession? {
        await harness.until { !harness.sessions.sessions.isEmpty }
        return harness.sessions.sessions.first
    }
}
