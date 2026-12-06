import Testing
@testable import CmuxTrace

@Suite("Engine lifecycle", .timeLimit(.minutes(1)))
@MainActor
struct EngineLifecycleTests {
    @Test func aSecondRunIsRefusedWhileOneIsActive() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [] }
        let first = try await harness.start([Fixtures.named("a", "Work", prompt: "Work")])
        await #expect(throws: WorkflowEngineError.runAlreadyActive(runID: first.runID)) {
            try await harness.start([Fixtures.named("b", "Other", prompt: "Other")])
        }
        await harness.engine.stop(runID: first.runID)

        harness.sessions.turns = { _ in [.answer("done")] }
        let next = try await harness.run([Fixtures.named("b", "Other", prompt: "Other")])
        #expect(next.status == .completed)
        #expect(next.runID != first.runID)
    }

    @Test func anInvalidWorkflowIsRefusedBeforeAnythingRuns() async throws {
        let harness = try EngineHarness()
        let invalid = Fixtures.workflow([.worker(Fixtures.worker("a", prompt: " "))])
        let problems = WorkflowValidator().errors(in: invalid)
        #expect(!problems.isEmpty)
        await #expect(throws: WorkflowEngineError.invalidWorkflow(problems)) {
            try await harness.engine.start(invalid, workingDirectory: EngineHarness.folder, variables: [:])
        }
        #expect(await harness.store.all(activeRunID: nil).isEmpty)
        #expect(harness.sessions.requests.isEmpty)
        #expect(await harness.engine.activeRunID == nil)
    }

    @Test func stopInterruptsTheRunAndEndsItsSessions() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [] }
        let first = try await harness.start([Fixtures.named("a", "Work", prompt: "Work"), Fixtures.named("b", "More", prompt: "More")])
        await harness.until { harness.sessions.sessions.first?.isWaiting == true }
        #expect(await harness.engine.reveal(runID: first.runID, blockID: "a"))
        #expect(harness.sessions.events.last == .revealed("s1"))

        await harness.engine.stop(runID: first.runID)

        let session = try #require(harness.sessions.sessions.first)
        #expect(session.wasAborted)
        #expect(session.isDisposed)
        #expect(harness.sessions.events.contains(.endedSessions(first.runID)))
        let final = try await harness.saved(first.runID)
        #expect(final.status == .interrupted)
        #expect(final.endedAtMs == EngineHarness.nowMs)
        #expect(final.blocks.map(\.status) == [.interrupted, .interrupted])
        #expect(final.blocks[0].sessions.map(\.endedAtMs) == [EngineHarness.nowMs])
        #expect(harness.sessions.requests.count == 1)
        #expect(harness.sessions.judgeCalls.isEmpty)
        #expect(await harness.engine.activeRunID == nil)
    }

    @Test func stopEndsSessionsThatOnlyReturnOnceTheirTerminalCloses() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [] }
        harness.sessions.waitsIgnoreCancellation = true
        let first = try await harness.start([Fixtures.named("a", "Work", prompt: "Work")])
        await harness.until { harness.sessions.sessions.first?.isWaiting == true }

        await harness.engine.stop(runID: first.runID)

        let final = try await harness.saved(first.runID)
        #expect(final.status == .interrupted)
        #expect(final.blocks[0].status == .interrupted)
        #expect(final.blocks[0].failureReason == nil)
    }

    @Test func stopShowsTheRunInterruptedBeforeItsStepHasUnwound() async throws {
        let harness = try EngineHarness()
        harness.steps.holdsScripts = true
        harness.steps.scriptsIgnoreCancellation = true
        harness.steps.scriptResult = WorkflowScriptResult(exitCode: 0, standardOutput: "late", standardError: "")
        let first = try await harness.start([Fixtures.scriptBlock("build", code: "make", outputVar: "out")])
        await harness.until { harness.steps.isScriptRunning }
        var updates = await harness.engine.updates().makeAsyncIterator()
        _ = await updates.next()

        let stopping = Task { await harness.engine.stop(runID: first.runID) }
        let interrupted = await updates.next()
        #expect(interrupted?.status == .interrupted)
        #expect(harness.steps.isScriptRunning)
        #expect(try await harness.saved(first.runID).status == .interrupted)

        // The script ends well after the Stop; its result must not bring the run back.
        harness.steps.finishScript()
        await stopping.value
        let final = try await harness.saved(first.runID)
        #expect(final.status == .interrupted)
        #expect(final.blocks[0].status == .interrupted)
        #expect(final.blocks[0].output == nil)
        #expect(final.variables["out"] == nil)
    }

    @Test func stopMarksARunPausedOnAnApprovalInterrupted() async throws {
        let harness = try EngineHarness()
        let paused = try await harness.run([Fixtures.approval("gate", message: "Go?")])
        #expect(paused.status == .pausedNeedsInput)

        await harness.engine.stop(runID: paused.runID)

        let final = try await harness.saved(paused.runID)
        #expect(final.status == .interrupted)
        #expect(final.blocks[0].status == .interrupted)
        await #expect(throws: WorkflowEngineError.notAwaitingApproval(blockID: "gate")) {
            try await harness.engine.approve(runID: paused.runID, blockID: "gate")
        }
    }

    @Test func stopLeavesAFinishedRunAlone() async throws {
        let harness = try EngineHarness()
        let completed = try await harness.run([Fixtures.named("a", "Work", prompt: "Work")])
        await harness.engine.stop(runID: completed.runID)
        let saved = try await harness.saved(completed.runID)
        #expect(saved == completed)
    }

    @Test func rerunStartsAFailedRunAgainFromScratch() async throws {
        let harness = try EngineHarness()
        var shipJudgements = 0
        harness.sessions.verdict = { call in
            guard call.request.blockID == "ship" else { return .success(summary: "built") }
            shipJudgements += 1
            return shipJudgements == 1 ? .failed(reason: "Upload refused") : .success(summary: "shipped")
        }
        let blocks = [Fixtures.named("build", "Build", prompt: "Build ${vars.version}"), Fixtures.named("ship", "Ship", prompt: "Ship")]
        let failed = try await harness.run(blocks, variables: ["version": "2.0"])
        #expect(failed.status == .failed)

        let rerun = try await harness.engine.rerun(runID: failed.runID)
        #expect(rerun.runID == failed.runID)
        #expect(rerun.variables == ["version": "2.0"])
        #expect(rerun.blocks.map(\.status) == [.pending, .pending])
        await harness.engine.waitUntilIdle()

        let final = try await harness.saved(failed.runID)
        #expect(final.status == .completed)
        #expect(final.blocks.map { $0.sessions.count } == [1, 1])
        // Every block starts a new conversation; none resumes the failed attempt.
        #expect(harness.sessions.requests.map(\.resumeSessionID) == [nil, nil, nil, nil])
        #expect(harness.sessions.requests.map(\.blockID) == ["build", "ship", "build", "ship"])
        #expect(harness.sessions.requests[2].prompt == "Build 2.0")
    }

    @Test func resumeContinuesAnInterruptedRunWhereItStopped() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { request in request.blockID == "ship" ? [] : [.answer("built")] }
        let first = try await harness.start([Fixtures.named("build", "Build", prompt: "Build"), Fixtures.named("ship", "Ship", prompt: "Ship")])
        await harness.until { harness.sessions.sessions.count == 2 && harness.sessions.sessions[1].isWaiting }
        await harness.engine.stop(runID: first.runID)

        let resumed = try await harness.engine.resumeInterrupted(runID: first.runID)
        #expect(resumed.blocks.map(\.status) == [.done, .pending])
        await harness.until { harness.sessions.sessions.count == 3 && harness.sessions.sessions[2].isWaiting }
        let request = harness.sessions.sessions[2].request
        #expect(request.blockID == "ship")
        #expect(request.resumeSessionID == "s2")

        harness.sessions.sessions[2].end(.answer("shipped"))
        await harness.engine.waitUntilIdle()
        let final = try await harness.saved(first.runID)
        #expect(final.status == .completed)
        #expect(final.blocks[1].sessions.map(\.sessionID) == ["s2", "s2"])
        #expect(harness.sessions.requests.filter { $0.blockID == "build" }.count == 1)
    }

    @Test func runsInAnotherStateAreRefused() async throws {
        let harness = try EngineHarness()
        let completed = try await harness.run([Fixtures.named("a", "Work", prompt: "Work")])
        await #expect(throws: WorkflowEngineError.runNotFailed(runID: completed.runID)) {
            try await harness.engine.rerun(runID: completed.runID)
        }
        await #expect(throws: WorkflowEngineError.runNotInterrupted(runID: completed.runID)) {
            try await harness.engine.resumeInterrupted(runID: completed.runID)
        }
        await #expect(throws: WorkflowEngineError.notAwaitingInput(blockID: "a")) {
            try await harness.engine.submitInput(runID: completed.runID, blockID: "a", rows: [])
        }
        await #expect(throws: WorkflowEngineError.runNotFound(runID: "missing")) {
            try await harness.engine.approve(runID: "missing", blockID: "gate")
        }
    }

    @Test func updatesStartWithTheCurrentStateThenFollowEveryChange() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [] }
        harness.sessions.verdict = { _ in nil }
        let first = try await harness.start([Fixtures.named("a", "Plan", prompt: "Plan")])
        await harness.until { harness.sessions.sessions.first?.isWaiting == true }

        var updates = await harness.engine.updates().makeAsyncIterator()
        let running = await updates.next()
        let savedRunning = try await harness.saved(first.runID)
        #expect(running?.blocks[0].status == .running)
        #expect(running == savedRunning)

        harness.sessions.sessions[0].end(.answer("the plan"))
        await harness.until { !harness.sessions.heldJudgementIndices.isEmpty }
        let judging = await updates.next()
        #expect(judging?.blocks[0].status == .judging)
        #expect(judging?.blocks[0].sessions.first?.workerOutput == "the plan")

        harness.sessions.release(judgement: 0, with: .success(summary: "planned"))
        let completed = await updates.next()
        #expect(completed?.status == .completed)
        #expect(completed?.blocks[0].sessions.first?.summary == "planned")
        await harness.engine.waitUntilIdle()
        let savedFinal = try await harness.saved(first.runID)
        #expect(completed == savedFinal)
    }

    @Test func theFinalStateIsSavedAndIsTheLastUpdate() async throws {
        let harness = try EngineHarness()
        let updates = await harness.engine.updates()
        let final = try await harness.run([Fixtures.named("a", "Work", prompt: "Work"), Fixtures.llm("b", prompt: "Sum up", outputVar: "out")])
        var iterator = updates.makeAsyncIterator()
        let last = await iterator.next()
        #expect(final.status == .completed)
        #expect(last == final)
        #expect(await harness.store.all(activeRunID: nil) == [final])
    }

    @Test(arguments: [
        (WorkflowEngineError.runAlreadyActive(runID: "r"), "A workflow is already running. Wait for it to finish or stop it first."),
        (.invalidWorkflow([
            WorkflowValidationError(code: .emptyName, message: "Pipeline name is required."),
            WorkflowValidationError(code: .noBlocks, message: "Pipeline must contain at least one block.")
        ]), "Pipeline name is required. Pipeline must contain at least one block."),
        (.runNotFound(runID: "r"), "Run not found."),
        (.notAwaitingApproval(blockID: "gate"), "This run is not waiting on an approval step."),
        (.notAwaitingInput(blockID: "leads"), "This run is not waiting on this input step."),
        (.inputRejected("Row 2, \"Site\" is required."), "Row 2, \"Site\" is required."),
        (.runNotFailed(runID: "r"), "Only a failed run can be run again."),
        (.runNotInterrupted(runID: "r"), "Only an interrupted run can be resumed."),
        (.missingWorkingDirectory(runID: "r"), "This run has no working folder to continue in.")
    ])
    func refusalsExplainThemselves(error: WorkflowEngineError, message: String) {
        #expect(error.message == message)
    }

    @Test(arguments: [ClaudePermissionMode.bypassPermissions, .acceptEdits])
    func everyRequestCarriesTheEnginesPermissionMode(mode: ClaudePermissionMode) async throws {
        let harness = try EngineHarness(permissionMode: mode)
        _ = try await harness.run([Fixtures.named("a", "Plan", prompt: "Plan"), Fixtures.llm("b", prompt: "Say")])
        let modes = harness.sessions.requests.map(\.permissionMode) + harness.sessions.judgeCalls.map(\.request.permissionMode)
        #expect(modes == [mode, mode, mode])
    }

    @Test func thePublicEngineBypassesPermissionsByDefault() async throws {
        let directory = try TestDirectory()
        let conditions = ConditionWaiter()
        let sessions = ScriptedSessionRunner(conditions: conditions)
        let engine = WorkflowEngine(
            sessionRunner: sessions,
            stepRunner: ScriptedStepRunner(conditions: conditions),
            runStore: WorkflowRunStore(folder: directory.url)
        )
        _ = try await engine.start(Fixtures.workflow([Fixtures.named("a", "Plan", prompt: "Plan")]), workingDirectory: EngineHarness.folder, variables: [:])
        await engine.waitUntilIdle()
        #expect(sessions.requests.map(\.permissionMode) == [.bypassPermissions])
    }
}
