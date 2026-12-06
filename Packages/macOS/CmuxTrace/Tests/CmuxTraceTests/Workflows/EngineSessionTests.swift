import Testing
@testable import CmuxTrace

@Suite("Engine sessions", .timeLimit(.minutes(1)))
@MainActor
struct EngineSessionTests {
    @Test func workersRunInOrderEachJudgedThenDisposed() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { request in [.answer("answer of \(request.blockID)")] }
        harness.sessions.verdict = { call in .success(summary: "summary of \(call.request.blockID)") }
        let final = try await harness.run([
            Fixtures.named("a", "Plan", prompt: "Plan the refactor"),
            Fixtures.named("b", "Implement", prompt: "Apply the plan")
        ])

        #expect(final.status == .completed)
        #expect(final.blocks.map(\.status) == [.done, .done])
        #expect(final.blocks[0].sessions.map(\.workerOutput) == ["answer of a"])
        #expect(final.blocks[0].sessions.map(\.summary) == ["summary of a"])
        let chained = "<previous_steps>\n- Plan: answer of a\n</previous_steps>\n\n<your_task>\nApply the plan\n</your_task>"
        #expect(harness.sessions.requests.map(\.prompt) == ["Plan the refactor", chained])
        #expect(harness.sessions.judgeCalls.map(\.goal) == ["Plan the refactor", chained])
        #expect(harness.sessions.judgeCalls.map(\.transcriptPath) == ["/transcripts/s1.jsonl", "/transcripts/s2.jsonl"])
        #expect(harness.sessions.events == [
            .started("s1"), .judged("Plan the refactor"), .disposed("s1"),
            .started("s2"), .judged(chained), .disposed("s2"),
            .endedSessions(final.runID)
        ])
    }

    @Test func sessionAndJudgeRequestsDescribeTheirStep() async throws {
        let harness = try EngineHarness()
        let final = try await harness.run([Fixtures.named("a", "Plan", prompt: "Plan ${vars.scope}")], variables: ["scope": "the engine"])
        #expect(harness.sessions.requests == [WorkflowSessionRequest(
            runID: final.runID,
            blockID: "a",
            workingDirectory: EngineHarness.folder,
            provider: .claude,
            prompt: "Plan the engine",
            model: Fixtures.sonnet,
            effort: .medium,
            permissionMode: .bypassPermissions,
            resumeSessionID: nil,
            title: "Plan"
        )])
        #expect(harness.sessions.judgeCalls.map(\.request) == [WorkflowSessionRequest(
            runID: final.runID,
            blockID: "a",
            workingDirectory: EngineHarness.folder,
            provider: .claude,
            prompt: "",
            model: .judge,
            effort: .orchestration,
            permissionMode: .bypassPermissions,
            resumeSessionID: nil,
            title: "Judge: Plan"
        )])
    }

    @Test func needsInputKeepsWatchingTheSameSessionUntilTheJudgeAccepts() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [.answer("Which database?")] }
        var judgements = 0
        harness.sessions.verdict = { _ in
            judgements += 1
            return judgements == 1 ? .needsInput(reason: "It asks which database") : .success(summary: "Migrated")
        }
        let first = try await harness.start([Fixtures.named("a", "Migrate", prompt: "Migrate the database")])
        await harness.until { harness.sessions.sessions.first?.waits == 2 && harness.sessions.sessions.first?.isWaiting == true }

        let waiting = try await harness.saved(first.runID)
        #expect(waiting.status == .pausedNeedsInput)
        #expect(waiting.blocks[0].status == .stuck)
        #expect(waiting.blocks[0].stuckReason == "It asks which database")
        #expect(await harness.engine.activeRunID == first.runID)
        let session = try #require(harness.sessions.sessions.first)
        #expect(!session.isDisposed)

        session.end(.answer("Used Postgres"))
        await harness.engine.waitUntilIdle()
        let final = try await harness.saved(first.runID)
        #expect(final.status == .completed)
        #expect(final.blocks[0].status == .done)
        #expect(final.blocks[0].sessions.map(\.workerOutput) == ["Used Postgres"])
        #expect(final.blocks[0].sessions.map(\.summary) == ["Migrated"])
        #expect(harness.sessions.sessions.count == 1)
        #expect(harness.sessions.judgeCalls.map(\.transcriptPath) == ["/transcripts/s1.jsonl", "/transcripts/s1.jsonl"])
        #expect(session.isDisposed)
    }

    @Test func aPermissionPromptInAWatchedSessionIsJudgedAndTheSessionKept() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [.ended(.needsInput), .answer("Done")] }
        var judgements = 0
        harness.sessions.verdict = { _ in
            judgements += 1
            return judgements == 1 ? .needsInput(reason: "Waiting on a permission") : .success(summary: "Finished")
        }
        let final = try await harness.run([Fixtures.named("a", "Edit", prompt: "Edit the file")])
        #expect(final.status == .completed)
        #expect(harness.sessions.sessions.count == 1)
        #expect(harness.sessions.sessions.first?.waits == 2)
        #expect(final.blocks[0].sessions.map(\.workerOutput) == ["Done"])
    }

    @Test func aFailedJudgementFailsTheBlockAndStopsTheRun() async throws {
        let harness = try EngineHarness()
        harness.sessions.verdict = { _ in .failed(reason: "Tests still fail") }
        let final = try await harness.run([
            Fixtures.named("a", "Fix", prompt: "Fix the tests"),
            Fixtures.named("b", "Ship", prompt: "Ship it")
        ])
        #expect(final.status == .failed)
        #expect(final.blocks.map(\.status) == [.failed, .pending])
        #expect(final.blocks[0].failureReason == "Tests still fail")
        #expect(harness.sessions.events == [.started("s1"), .judged("Fix the tests"), .disposed("s1"), .endedSessions(final.runID)])
    }

    @Test(arguments: [
        (WorkflowTurnEnd.processExited, "The Claude process exited before finishing its turn."),
        (WorkflowTurnEnd.terminalClosed, "Terminal was closed before Claude finished responding.")
    ])
    func aBrokenSessionFailsItsBlockWithoutAJudgement(end: WorkflowTurnEnd, reason: String) async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [.ended(end)] }
        let final = try await harness.run([Fixtures.named("a", "Fix", prompt: "Fix it")])
        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == reason)
        #expect(final.blocks[0].sessions.map(\.endedAtMs) == [EngineHarness.nowMs])
        #expect(harness.sessions.judgeCalls.isEmpty)
    }

    @Test func aSessionThatCannotStartFailsItsBlock() async throws {
        let harness = try EngineHarness()
        harness.sessions.startFailure = { _ in "Claude did not start a session within 90s." }
        let final = try await harness.run([Fixtures.named("a", "Fix", prompt: "Fix it")])
        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == "Claude did not start a session within 90s.")
        #expect(final.blocks[0].sessions.isEmpty)
        #expect(harness.sessions.judgeCalls.isEmpty)
    }

    @Test func aLoopIteratesUntilItsEvaluatorReportsLoopDone() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { request in [.answer("pass by \(request.blockID)")] }
        var evaluations = 0
        harness.sessions.verdict = { call in
            guard call.request.blockID == "again" else { return .success(summary: "drafted") }
            evaluations += 1
            return evaluations < 2 ? .success(summary: "needs another pass") : .loopDone(summary: "polished")
        }
        let final = try await harness.run([
            Fixtures.named("draft", "Draft", prompt: "Write the draft"),
            Fixtures.loop("again", backTo: "draft", maxIterations: 5)
        ])
        #expect(final.status == .completed)
        #expect(final.blocks.map { $0.sessions.count } == [2, 2])
        #expect(final.blocks[1].sessions.last?.summary == "polished")
        #expect(harness.sessions.requests.map(\.blockID) == ["draft", "again", "draft", "again"])
        // Each iteration resumes the conversations of the previous one.
        #expect(harness.sessions.requests.map(\.resumeSessionID) == [nil, nil, "s1", "s2"])
        let evaluator = harness.sessions.requests[1]
        #expect(evaluator.prompt == "<previous_steps>\n- Draft: pass by draft\n</previous_steps>\n\n<your_task>\nLoop evaluator (max 5 iterations).\n\nGoal: Polish the draft\n\nReport SUCCESS if a new iteration is needed, or LOOP_DONE if the goal is met.\n</your_task>")
        #expect(evaluator.model == .judge)
        #expect(evaluator.effort == .orchestration)
    }

    @Test func aLoopStopsAfterItsLastIteration() async throws {
        let harness = try EngineHarness()
        harness.sessions.verdict = { _ in .success(summary: "again") }
        let final = try await harness.run([
            Fixtures.named("draft", "Draft", prompt: "Write the draft"),
            Fixtures.loop("again", backTo: "draft", maxIterations: 3),
            Fixtures.named("after", "Publish", prompt: "Publish")
        ])
        #expect(final.status == .completed)
        #expect(final.blocks.map { $0.sessions.count } == [3, 3, 1])
        #expect(harness.sessions.judgeCalls.count == 7)
    }

    @Test func aWorkerThatRestartsEachIterationStartsAFreshConversation() async throws {
        let harness = try EngineHarness()
        let draft = WorkerBlock(id: "draft", name: "Draft", prompt: "Write", model: Fixtures.sonnet, effort: .medium, restartEachIteration: true)
        let final = try await harness.run([.worker(draft), Fixtures.loop("again", backTo: "draft", maxIterations: 2)])
        #expect(final.status == .completed)
        #expect(harness.sessions.requests.map(\.blockID) == ["draft", "again", "draft", "again"])
        #expect(harness.sessions.requests.map(\.resumeSessionID) == [nil, nil, nil, "s2"])
        #expect(final.blocks[0].sessions.map(\.sessionID) == ["s1", "s3"])
    }

    @Test func aPermissionPromptFailsAnUnattendedTurn() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [.ended(.needsInput)] }
        let final = try await harness.run([Fixtures.llm("ask", prompt: "Say hi")])
        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == "Claude hit a permission prompt this unattended step cannot answer.")
        #expect(harness.sessions.judgeCalls.isEmpty)
    }

    @Test func anLLMAnswerBecomesTheOutputAndItsVariable() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [.answer("Engines run blocks.")] }
        let final = try await harness.run(
            [Fixtures.llm("ask", prompt: "Summarize ${topic} for ${vars.reader}", outputVar: "summary")],
            variables: ["topic": "engines", "reader": "the owner"]
        )
        #expect(harness.sessions.requests.map(\.prompt) == ["Summarize engines for the owner"])
        #expect(harness.sessions.requests.map(\.effort) == [.high])
        #expect(final.blocks[0].output == "Engines run blocks.")
        #expect(final.variables["summary"] == "Engines run blocks.")
        #expect(harness.sessions.judgeCalls.isEmpty)
        #expect(harness.sessions.sessions.allSatisfy { $0.isDisposed })
    }

    @Test func anEvaluatorPassesWithTheJudgesSummary() async throws {
        let harness = try EngineHarness()
        harness.sessions.verdict = { _ in .success(summary: "Coverage is 91%") }
        let final = try await harness.run([Fixtures.evaluator("gate", goal: "Check ${vars.metric}")], variables: ["metric": "coverage"])
        #expect(final.status == .completed)
        #expect(final.blocks[0].output == "Coverage is 91%")
        #expect(harness.sessions.requests.map(\.prompt) == ["Check coverage"])
        #expect(harness.sessions.requests.map(\.effort) == [.orchestration])
        #expect(harness.sessions.judgeCalls.map(\.goal) == ["Check coverage"])
    }

    @Test(arguments: [OrchestratorDecision.failed(reason: "Coverage is 12%"), .needsInput(reason: "Coverage is 12%")])
    func anEvaluatorFailsOnAnyOtherDecision(decision: OrchestratorDecision) async throws {
        let harness = try EngineHarness()
        harness.sessions.verdict = { _ in decision }
        let final = try await harness.run([Fixtures.evaluator("gate", goal: "Check coverage")])
        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == "Evaluation failed: Coverage is 12%")
    }

    @Test func aConcatReduceJoinsTheListLines() async throws {
        let harness = try EngineHarness()
        let final = try await harness.run([Fixtures.reduce("sum", mode: .concat, inputVar: "leads", outputVar: "joined")], variables: ["leads": " a \n\nb\n c "])
        #expect(final.blocks[0].output == "a, b, c")
        #expect(final.variables["joined"] == "a, b, c")
        #expect(harness.sessions.requests.isEmpty)
    }

    @Test func anLLMReduceKeepsWhatTheSessionAnswered() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [.answer("x and y together")] }
        harness.sessions.verdict = { _ in .success(summary: "Merged two leads") }
        let final = try await harness.run(
            [Fixtures.reduce("sum", mode: .llm, inputVar: "leads", outputVar: "joined")],
            variables: ["leads": "x\ny", "topic": "leads"]
        )
        let request = try #require(harness.sessions.requests.first)
        #expect(request.prompt == "Merge leads\n\n<input>\nx\ny\n</input>")
        #expect(request.model == .appDefault)
        #expect(request.effort == .orchestration)
        #expect(harness.sessions.judgeCalls.map(\.goal) == [request.prompt])
        #expect(final.blocks[0].output == "x and y together")
        #expect(final.variables["joined"] == "x and y together")
    }
}
