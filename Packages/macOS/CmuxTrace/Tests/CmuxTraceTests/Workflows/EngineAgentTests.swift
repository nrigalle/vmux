import Testing
@testable import CmuxTrace

@Suite("Engine agents", .timeLimit(.minutes(1)))
@MainActor
struct EngineAgentTests {
    private let planner = Fixtures.planner
    private let coder = Fixtures.coder

    /// A prompt as a later step receives it: earlier steps' results, then its task.
    private func chained(_ upstream: [String], _ task: String) -> String {
        "<previous_steps>\n\(upstream.joined(separator: "\n"))\n</previous_steps>\n\n<your_task>\n\(task)\n</your_task>"
    }

    @Test func anAgentStartsOnceThenTakesLaterStepsBySendOrByResume() async throws {
        let harness = try EngineHarness()
        let paused = try await harness.run([
            Fixtures.agentWorker("plan", "Plan", prompt: "Plan the change", agent: planner),
            Fixtures.agentWorker("refine", "Refine", prompt: "Refine it", agent: planner),
            Fixtures.approval("gate", message: "Go?"),
            Fixtures.agentWorker("ship", "Ship", prompt: "Ship it", agent: planner),
        ], agents: [planner])

        #expect(paused.status == .pausedNeedsInput)
        #expect(harness.sessions.requests == [WorkflowSessionRequest(
            runID: paused.runID,
            blockID: "plan",
            workingDirectory: EngineHarness.folder,
            provider: .claude,
            prompt: "Plan the change",
            model: planner.model,
            effort: .high,
            permissionMode: .acceptEdits,
            resumeSessionID: nil,
            title: "Planner"
        )])
        // The idle session took the next step's prompt; it closed when the run paused.
        let session = try #require(harness.sessions.sessions.first)
        #expect(session.sent == [chained(["- Plan: done"], "Refine it")])
        #expect(session.isDisposed)
        #expect(paused.agentSessions == [WorkflowAgentInstance(agentID: "planner"): AgentSessionRecord(sessionID: "s1", provider: .claude)])

        _ = try await harness.engine.approve(runID: paused.runID, blockID: "gate")
        await harness.engine.waitUntilIdle()
        #expect(harness.sessions.requests.count == 2)
        let resumed = try #require(harness.sessions.requests.last)
        #expect(resumed.resumeSessionID == "s1")
        #expect(resumed.title == "Planner")
        #expect(resumed.prompt == chained(["- Plan: done", "- Refine: done", "- Sign off: approved"], "Ship it"))
        let final = try await harness.saved(paused.runID)
        #expect(final.status == .completed)
        #expect(final.blocks.filter { !$0.sessions.isEmpty }.map { $0.sessions.map(\.sessionID) } == [["s1"], ["s1"], ["s1"]])
    }

    @Test func anAgentSessionStaysOpenOnlyWhileALaterStepUsesIt() async throws {
        let harness = try EngineHarness()
        let final = try await harness.run([
            Fixtures.agentWorker("a", "Plan", prompt: "Plan", agent: planner),
            Fixtures.agentWorker("b", "Code", prompt: "Code", agent: coder),
            Fixtures.agentWorker("c", "Review", prompt: "Review", agent: planner),
        ], agents: [planner, coder])

        #expect(final.status == .completed)
        let code = chained(["- Plan: done"], "Code")
        let review = chained(["- Plan: done", "- Code: done"], "Review")
        #expect(harness.sessions.events == [
            .started("s1"), .judged("Plan"),
            .started("s2"), .judged(code), .disposed("s2"),
            .sent("s1", review), .judged(review), .disposed("s1"),
            .endedSessions(final.runID),
        ])
        let codex = try #require(harness.sessions.requests.last)
        #expect(codex.provider == .codex)
        #expect(codex.model == coder.model)
        #expect(codex.effort == .ultra)
        #expect(codex.permissionMode == .bypassPermissions)
        #expect(codex.title == "Coder")
    }

    @Test func aLoopKeepsItsAgentOpenUntilItsLastIteration() async throws {
        let harness = try EngineHarness()
        harness.sessions.verdict = { _ in .success(summary: "again") }
        let final = try await harness.run([
            Fixtures.agentWorker("draft", "Draft", prompt: "Draft", agent: planner),
            Fixtures.loop("again", backTo: "draft", maxIterations: 2),
            Fixtures.named("after", "Publish", prompt: "Publish"),
        ], agents: [planner])

        #expect(final.status == .completed)
        #expect(harness.sessions.requests.map(\.title) == ["Planner", "Repeat", "Repeat", "Publish"])
        let secondDraft = try #require(harness.sessions.sessions.first?.sent.first)
        #expect(harness.sessions.sessions.first?.sent.count == 1)
        let events = harness.sessions.events
        let sent = try #require(events.firstIndex(of: .sent("s1", secondDraft)))
        let closed = try #require(events.firstIndex(of: .disposed("s1")))
        let secondEvaluation = try #require(events.lastIndex(of: .started("s2")))
        // Open through the first iteration's evaluation, closed once the last iteration no longer needs it.
        #expect(events.filter { $0 == .disposed("s1") }.count == 1)
        #expect(sent < closed && closed < secondEvaluation)
    }

    @Test func aWorkerThatRestartsEachIterationStartsItsAgentAfresh() async throws {
        let harness = try EngineHarness()
        harness.sessions.verdict = { _ in .success(summary: "again") }
        let final = try await harness.run([
            Fixtures.agentWorker("draft", "Draft", prompt: "Draft", agent: planner, restartsEachIteration: true),
            Fixtures.loop("again", backTo: "draft", maxIterations: 2),
        ], agents: [planner])

        #expect(final.status == .completed)
        #expect(harness.sessions.requests.filter { $0.title == "Planner" }.map(\.resumeSessionID) == [nil, nil])
        #expect(harness.sessions.sessions.first?.sent.isEmpty == true)
        #expect(final.agentSessions[WorkflowAgentInstance(agentID: "planner")]?.sessionID == "s3")
    }

    @Test func aSessionThatNoLongerTakesTextIsResumedByID() async throws {
        let harness = try EngineHarness()
        harness.sessions.sendFailure = { _, _ in "The terminal is gone." }
        let final = try await harness.run([
            Fixtures.agentWorker("a", "Plan", prompt: "Plan", agent: planner),
            Fixtures.agentWorker("b", "Refine", prompt: "Refine", agent: planner),
        ], agents: [planner])

        #expect(final.status == .completed)
        #expect(harness.sessions.requests.map(\.resumeSessionID) == [nil, "s1"])
        #expect(harness.sessions.requests.last?.prompt == chained(["- Plan: done"], "Refine"))
        let events = harness.sessions.events
        let closed = try #require(events.firstIndex(of: .disposed("s1")))
        let restarted = try #require(events.lastIndex(of: .started("s1")))
        #expect(closed < restarted)
    }

    @Test func judgesRunWithTheJudgeAgentOrTheEvaluatorsAgent() async throws {
        let harness = try EngineHarness()
        let final = try await harness.run([
            Fixtures.agentWorker("a", "Plan", prompt: "Plan", agent: planner),
            .evaluator(EvaluatorBlock(id: "e", name: "Gate", goal: "Check it", evaluatorModel: .judge, evaluatorAgentID: "planner")),
            .loop(LoopBlock(id: "l", name: "Repeat", loopBackToBlockID: "a", goal: "Polish", maxIterations: 1, evaluatorModel: .judge, evaluatorAgentID: "planner")),
            Fixtures.named("inline", "Inline", prompt: "Inline"),
        ], agents: [planner, coder], judge: "coder")

        #expect(final.status == .completed)
        let judges = harness.sessions.judgeCalls.map(\.request)
        #expect(judges.map(\.provider) == [.codex, .claude, .claude, .codex])
        #expect(judges.map(\.model) == [coder.model, planner.model, planner.model, coder.model])
        #expect(judges.map(\.effort) == [.ultra, .high, .high, .ultra])
        #expect(judges.map(\.permissionMode) == [.bypassPermissions, .acceptEdits, .acceptEdits, .bypassPermissions])
        // The evaluator and the loop evaluator took their turns in the planner's conversation.
        #expect(harness.sessions.requests.map(\.title) == ["Planner", "Inline"])
        #expect(harness.sessions.sessions.first?.sent.count == 2)
        #expect(harness.sessions.judgeCalls.prefix(3).map(\.transcriptPath) == Array(repeating: "/transcripts/s1.jsonl", count: 3))
    }

    @Test func workersSharingAnAgentRunNumberedCopiesOfIt() async throws {
        let harness = try EngineHarness()
        let parallel = WorkflowBlock.parallel(ParallelBlock(
            id: "par",
            name: "Fan out",
            workers: [
                WorkerBlock(id: "w1", name: "One", prompt: "Part one", model: .appDefault, effort: .low, agentID: "planner"),
                WorkerBlock(id: "w2", name: "Two", prompt: "Part two", model: .appDefault, effort: .low, agentID: "planner"),
                WorkerBlock(id: "w3", name: "Three", prompt: "Part three", model: .appDefault, effort: .low, agentID: "coder"),
            ],
            mergerGoal: "Combine",
            mergerModel: .appDefault
        ))
        let final = try await harness.run([parallel, Fixtures.agentWorker("after", "Wrap", prompt: "Wrap up", agent: planner)], agents: [planner, coder])

        #expect(final.status == .completed)
        #expect(harness.sessions.requests.map(\.title) == ["Planner 1", "Planner 2", "Coder", "Fan out: merger", "Planner"])
        #expect(harness.sessions.requests.map(\.provider) == [.claude, .claude, .codex, .claude, .claude])
        #expect(harness.sessions.requests.map(\.resumeSessionID) == [nil, nil, nil, nil, nil])
        #expect(final.agentSessions == [
            WorkflowAgentInstance(agentID: "planner", copy: 1): AgentSessionRecord(sessionID: "s1", provider: .claude),
            WorkflowAgentInstance(agentID: "planner", copy: 2): AgentSessionRecord(sessionID: "s2", provider: .claude),
            WorkflowAgentInstance(agentID: "coder"): AgentSessionRecord(sessionID: "s3", provider: .codex),
            WorkflowAgentInstance(agentID: "planner"): AgentSessionRecord(sessionID: "s5", provider: .claude),
        ])
        #expect(harness.sessions.sessions.prefix(3).allSatisfy { $0.isDisposed })
    }

    @Test func aPoolWithAnAgentKeepsOneConversationPerLane() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { request in [.answer("did \(request.prompt)")] }
        harness.sessions.replies = { _, text in [.answer("did \(text)")] }
        let pool = WorkflowBlock.pool(PoolBlock(
            id: "pool", name: "Drain", listVar: "rows", itemVar: "item", concurrency: 2,
            prompt: "Process ${vars.item}", model: .appDefault, effort: .low, outputVar: "results", agentID: "coder"
        ))
        let final = try await harness.run([pool], variables: ["rows": "a\nb\nc\nd"], agents: [coder])

        #expect(final.status == .completed)
        #expect(final.blocks[0].output == "did Process a\ndid Process b\ndid Process c\ndid Process d")
        #expect(Set(harness.sessions.requests.map(\.title)) == ["Coder 1", "Coder 2"])
        #expect(harness.sessions.requests.count == 2)
        #expect(harness.sessions.sessions.flatMap(\.sent).count == 2)
        #expect(Set(final.agentSessions.keys) == [WorkflowAgentInstance(agentID: "coder", copy: 1), WorkflowAgentInstance(agentID: "coder", copy: 2)])
        // Items sharing a lane's session keep their own answers and verdicts.
        #expect(Set(final.blocks[0].sessions.compactMap(\.workerOutput)).count == 4)
        #expect(final.blocks[0].sessions.map(\.verdict?.kind) == Array(repeating: .success, count: 4))
    }

    @Test func aPoolRunningOneSessionAtATimeUsesItsAgentsOwnConversation() async throws {
        let harness = try EngineHarness()
        let pool = WorkflowBlock.pool(PoolBlock(
            id: "pool", name: "Drain", listVar: "rows", itemVar: "item", concurrency: 1,
            prompt: "Process ${vars.item}", model: .appDefault, effort: .low, outputVar: nil, agentID: "coder"
        ))
        let final = try await harness.run([pool], variables: ["rows": "a\nb\nc"], agents: [coder])

        #expect(final.status == .completed)
        #expect(harness.sessions.requests.map(\.title) == ["Coder"])
        #expect(harness.sessions.sessions.first?.sent == ["Process b", "Process c"])
        #expect(Array(final.agentSessions.keys) == [WorkflowAgentInstance(agentID: "coder")])
    }

    @Test func aPoolLaneWhoseTurnBrokeResumesItsConversationForTheNextItem() async throws {
        let harness = try EngineHarness()
        harness.sessions.replies = { _, text in text == "Process b" ? [.ended(.processExited)] : [.answer("did \(text)")] }
        let pool = WorkflowBlock.pool(PoolBlock(
            id: "pool", name: "Drain", listVar: "rows", itemVar: "item", concurrency: 1,
            prompt: "Process ${vars.item}", model: .appDefault, effort: .low, outputVar: nil, agentID: "coder"
        ))
        let final = try await harness.run([pool], variables: ["rows": "a\nb\nc"], agents: [coder])

        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == "1/3 pool workers failed: #2: The Claude process exited before finishing this item.")
        #expect(harness.sessions.requests.map(\.resumeSessionID) == [nil, "s1"])
        #expect(harness.sessions.requests.last?.prompt == "Process c")
        #expect(harness.sessions.sessions.first?.sent == ["Process b"])
        #expect(harness.sessions.sessions.first?.isDisposed == true)
    }

    @Test func aMergerOnItsWorkersAgentContinuesThatConversation() async throws {
        let harness = try EngineHarness()
        let parallel = WorkflowBlock.parallel(ParallelBlock(
            id: "par",
            name: "Fan out",
            workers: [WorkerBlock(id: "w1", name: "One", prompt: "Research", model: .appDefault, effort: .low, agentID: "planner")],
            mergerGoal: "Combine",
            mergerModel: .appDefault,
            mergerAgentID: "planner"
        ))
        let final = try await harness.run([parallel], agents: [planner])

        #expect(final.status == .completed)
        #expect(harness.sessions.requests.map(\.title) == ["Planner"])
        #expect(harness.sessions.sessions.first?.sent.count == 1)
        #expect(harness.sessions.sessions.first?.sent.first?.hasPrefix("Merge the results of 1 parallel worker(s).") == true)
    }

    @Test func aParallelAgentWorkerNeedingInputKeepsItsSessionOpen() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { request in request.title == "Planner" ? [.answer("Which repository?"), .answer("Used the app repo")] : [.answer("merged")] }
        var workerJudgements = 0
        harness.sessions.verdict = { call in
            guard call.goal == "Research" else { return .success(summary: "ok") }
            workerJudgements += 1
            return workerJudgements == 1 ? .needsInput(reason: "Which repository?") : .success(summary: "researched")
        }
        let parallel = WorkflowBlock.parallel(ParallelBlock(
            id: "par",
            name: "Fan out",
            workers: [WorkerBlock(id: "w1", name: "One", prompt: "Research", model: .appDefault, effort: .low, agentID: "planner")],
            mergerGoal: "Combine",
            mergerModel: .appDefault
        ))
        let final = try await harness.run([parallel], agents: [planner])

        #expect(final.status == .completed)
        #expect(harness.sessions.requests.map(\.title) == ["Planner", "Fan out: merger"])
        let session = try #require(harness.sessions.sessions.first)
        #expect(session.waits == 2)
        #expect(session.sent.isEmpty)
        #expect(final.blocks[0].parallel?.workerRuns.first?.sessions.map(\.workerOutput) == ["Used the app repo"])
    }

    @Test func aMapWithAnAgentTakesItsItemsInOneConversation() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { request in [.answer("about \(request.prompt)")] }
        harness.sessions.replies = { _, text in [.answer("about \(text)")] }
        let map = MapBlock(
            id: "each", name: "Each", listVar: "rows", itemVar: "item", prompt: "Describe ${item}",
            model: Fixtures.sonnet, effort: .low, outputVar: "notes", agentID: "planner"
        )
        let final = try await harness.run([.map(map)], variables: ["rows": "x\ny\nz"], agents: [planner])

        #expect(final.blocks[0].output == "about Describe x\nabout Describe y\nabout Describe z")
        #expect(harness.sessions.requests.map(\.title) == ["Planner"])
        #expect(harness.sessions.sessions.first?.sent == ["Describe y", "Describe z"])
        #expect(harness.sessions.judgeCalls.isEmpty)
    }

    @Test func mergersAndAnswersRunInTheirAgentsConversation() async throws {
        let harness = try EngineHarness()
        harness.sessions.replies = { _, text in [.answer("reply to \(text.prefix(9))")] }
        let parallel = WorkflowBlock.parallel(ParallelBlock(
            id: "par",
            name: "Fan out",
            workers: [WorkerBlock(id: "w1", name: "One", prompt: "Research", model: .appDefault, effort: .low)],
            mergerGoal: "Combine",
            mergerModel: .appDefault,
            mergerAgentID: "coder"
        ))
        let final = try await harness.run([
            parallel,
            .llm(LLMBlock(id: "q", name: "Ask", prompt: "Summarize", model: .appDefault, effort: .low, outputVar: "summary", agentID: "coder")),
            .reduce(ReduceBlock(id: "r", name: "Reduce", inputVar: "rows", mode: .llm, separator: "", mergerGoal: "Merge them", mergerModel: .appDefault, outputVar: "merged", mergerAgentID: "coder")),
        ], variables: ["rows": "x\ny"], agents: [coder])

        #expect(final.status == .completed)
        #expect(harness.sessions.requests.map(\.title) == ["Fan out: One", "Coder"])
        #expect(harness.sessions.requests.last?.provider == .codex)
        #expect(harness.sessions.sessions.last?.sent == ["Summarize", "Merge them\n\n<input>\nx\ny\n</input>"])
        #expect(final.variables["summary"] == "reply to Summarize")
        #expect(final.variables["merged"] == "reply to Merge the")
    }

    @Test func revealBringsForwardTheAgentSessionThatServedADoneStep() async throws {
        let harness = try EngineHarness()
        harness.sessions.replies = { _, _ in [] }
        let first = try await harness.start([
            Fixtures.agentWorker("plan", "Plan", prompt: "Plan", agent: planner),
            Fixtures.agentWorker("refine", "Refine", prompt: "Refine", agent: planner),
        ], agents: [planner])
        await harness.until { harness.sessions.sessions.first?.sent.count == 1 && harness.sessions.sessions.first?.isWaiting == true }

        #expect(await harness.engine.reveal(runID: first.runID, blockID: "plan"))
        #expect(harness.sessions.events.last == .revealed("s1"))
        #expect(await harness.engine.reveal(runID: first.runID, blockID: "refine"))
        #expect(await harness.engine.reveal(runID: first.runID, blockID: "plan", sub: .merger) == false)
        await harness.engine.stop(runID: first.runID)
    }
}
