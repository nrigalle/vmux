import Testing
@testable import CmuxTrace

@Suite("Engine parallel blocks", .timeLimit(.minutes(1)))
@MainActor
struct EngineParallelTests {
    private let topic = ["topic": "engines"]

    @Test func workersRunTogetherThenTheMergerCombinesTheirAnswers() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { request in
            [.answer(request.title == "Fan out: merger" ? "merged findings" : "answer to \(request.prompt)")]
        }
        let final = try await harness.run([
            Fixtures.fanOut(mergerGoal: "Combine ${vars.topic}"),
            Fixtures.named("after", "Report", prompt: "Report")
        ], variables: topic)

        #expect(final.status == .completed)
        // Both workers are running before either turn is judged.
        #expect(Array(harness.sessions.events.prefix(2)) == [.started("s1"), .started("s2")])
        #expect(harness.sessions.requests.prefix(2).map(\.prompt) == ["Task w1 on engines", "Task w2 on engines"])
        // Each worker is judged against the prompt it was sent.
        #expect(Set(harness.sessions.judgeCalls.prefix(2).map(\.goal)) == ["Task w1 on engines", "Task w2 on engines"])
        let merger = try #require(harness.sessions.requests.first { $0.title == "Fan out: merger" })
        #expect(merger.prompt == """
        Merge the results of 2 parallel worker(s).

        Worker outputs:
        - Worker w1: answer to Task w1 on engines
        - Worker w2: answer to Task w2 on engines

        Merger goal: Combine engines
        """)
        #expect(merger.model == .appDefault)
        #expect(merger.effort == .orchestration)
        let parallel = try #require(final.blocks[0].parallel)
        #expect(parallel.workerRuns.map(\.status) == [.done, .done])
        #expect(parallel.mergerStatus == .done)
        #expect(final.blocks[0].resolvedOutput == "merged findings")
        #expect(harness.sessions.requests.last?.prompt == "<previous_steps>\n- Fan out: merged findings\n</previous_steps>\n\n<your_task>\nReport\n</your_task>")
    }

    @Test func aFailingWorkerStopsItsSiblingsAndFailsTheBlock() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { request in request.title == "Fan out: Worker w2" ? [] : [.answer("broken build")] }
        harness.sessions.verdict = { call in
            call.goal.hasPrefix("Task w1") ? .failed(reason: "w1 broke the build") : .success(summary: "ok")
        }
        let final = try await harness.run([Fixtures.fanOut(), Fixtures.named("after", "Report", prompt: "Report")], variables: topic)

        #expect(final.status == .failed)
        #expect(final.blocks.map(\.status) == [.failed, .pending])
        #expect(final.blocks[0].failureReason == "w1 broke the build")
        let parallel = try #require(final.blocks[0].parallel)
        #expect(parallel.workerRuns.map(\.status) == [.failed, .interrupted])
        #expect(parallel.mergerStatus == .interrupted)
        #expect(parallel.mergerSessions.isEmpty)
        let sibling = try #require(harness.sessions.sessions.first { $0.request.title == "Fan out: Worker w2" })
        #expect(sibling.wasAborted)
        #expect(sibling.isDisposed)
        #expect(harness.sessions.requests.count == 2)
    }

    @Test func aWorkerNeedingInputIsResumedByIdUntilAccepted() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [.answer("working")] }
        var firstWorkerJudgements = 0
        harness.sessions.verdict = { call in
            guard call.goal.hasPrefix("Task w1") else { return .success(summary: "ok") }
            firstWorkerJudgements += 1
            return firstWorkerJudgements == 1 ? .needsInput(reason: "Which repository?") : .success(summary: "done")
        }
        let final = try await harness.run([Fixtures.fanOut()], variables: topic)

        #expect(final.status == .completed)
        let resumed = harness.sessions.requests.filter { $0.title == "Fan out: Worker w1" }
        #expect(resumed.map(\.prompt) == ["Task w1 on engines", ""])
        #expect(resumed.map(\.resumeSessionID) == [nil, "s1"])
        let worker = try #require(final.blocks[0].parallel?.workerRuns.first)
        #expect(worker.status == .done)
        #expect(worker.sessions.map(\.sessionID) == ["s1", "s1"])
        #expect(worker.sessions.map(\.promptSent) == ["Task w1 on engines", ""])
        // The worker's session is killed before its turn is judged.
        let events = harness.sessions.events
        let killed = try #require(events.firstIndex(of: .disposed("s1")))
        let judged = try #require(events.firstIndex(of: .judged("Task w1 on engines")))
        #expect(killed < judged)
    }

    @Test func aWorkerThatKeepsNeedingInputFailsAfterTwelveTurns() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [.answer("still unsure")] }
        harness.sessions.verdict = { call in
            call.goal.hasPrefix("Task w1") ? .needsInput(reason: "Unsure") : .success(summary: "ok")
        }
        let final = try await harness.run([Fixtures.fanOut()], variables: topic)

        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == "Parallel worker did not converge after 12 turns. Last output: still unsure")
        #expect(harness.sessions.judgeCalls.filter { $0.goal.hasPrefix("Task w1") }.count == 12)
        #expect(harness.sessions.requests.filter { $0.title == "Fan out: Worker w1" }.count == 12)
        #expect(!harness.sessions.requests.contains { $0.title == "Fan out: merger" })
    }

    @Test func revealBringsTheAddressedLiveSessionForward() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [] }
        let first = try await harness.start([Fixtures.fanOut()], variables: topic)
        await harness.until { harness.sessions.sessions.count == 2 && harness.sessions.sessions.allSatisfy { $0.isWaiting } }

        #expect(await harness.engine.reveal(runID: first.runID, blockID: "par", sub: .worker("w2")))
        #expect(harness.sessions.events.last == .revealed("s2"))
        #expect(await harness.engine.reveal(runID: first.runID, blockID: "par", sub: .merger) == false)
        #expect(await harness.engine.reveal(runID: "another-run", blockID: "par", sub: .worker("w2")) == false)
        #expect(harness.sessions.events.filter { if case .revealed = $0 { return true } else { return false } }.count == 1)
        await harness.engine.stop(runID: first.runID)
    }
}
