import Testing
@testable import CmuxTrace

@Suite("Run lifecycle")
struct RunLifecycleTests {
    private func start(_ workflow: Workflow = Fixtures.threeStep()) -> WorkflowRunState {
        WorkflowRunState(starting: workflow, runID: "r1", startedAtMs: 0, cwd: "/work")
    }

    private func succeed(_ state: inout WorkflowRunState, _ blockID: String, summary: String = "ok", at time: Double = 0) {
        state.applyBlockSpawned(blockID: blockID, sessionID: "session-\(blockID)", promptSent: "p", at: time)
        state.applyBlockStopped(blockID: blockID, at: time)
        state.applyDecision(blockID: blockID, decision: .success(summary: summary), at: time)
    }

    @Test func freshRunsArePendingAndDispatchInOrder() {
        var state = start()
        #expect(state.status == .running)
        #expect(state.endedAtMs == nil)
        #expect(state.blocks.map(\.status) == [.pending, .pending, .pending])
        #expect(state.nextPendingBlockID == "a")
        for block in ["a", "b", "c"] { succeed(&state, block) }
        #expect(state.nextPendingBlockID == nil)
    }

    @Test func workerLifecycle() {
        var state = start()
        state.applyBlockSpawned(blockID: "a", sessionID: "session-a", promptSent: "Plan the refactor", at: 10)
        #expect(state.blocks[0].status == .running)
        #expect(state.blocks[0].sessions[0].promptSent == "Plan the refactor")
        #expect(state.blocks[0].startedAtMs == 10)
        state.applyBlockStopped(blockID: "a", at: 15)
        #expect(state.blocks[0].status == .judging)
        #expect(state.blocks[0].sessions[0].endedAtMs == 15)
        state.applyDecision(blockID: "a", decision: .success(summary: "Plan ready"), at: 20)
        #expect(state.blocks[0].status == .done)
        #expect(state.blocks[0].sessions[0].summary == "Plan ready")
        #expect(state.blocks[0].endedAtMs == 20)
        #expect(state.blocks[1].status == .pending)
        #expect(state.status == .running)
    }

    @Test func theLastSuccessCompletesTheRun() {
        var state = start()
        for block in ["a", "b", "c"] { succeed(&state, block, at: 50) }
        #expect(state.status == .completed)
        #expect(state.endedAtMs == 50)
        #expect(state.blocks.map { $0.sessions.last?.summary } == ["ok", "ok", "ok"])
    }

    @Test func loopDoneCountsAsSuccessAndNeedsInputPauses() {
        var state = start()
        state.applyBlockSpawned(blockID: "a", sessionID: "s", promptSent: "p", at: 0)
        state.applyBlockStopped(blockID: "a", at: 0)
        state.applyDecision(blockID: "a", decision: .loopDone(summary: "loop ended"), at: 30)
        #expect(state.blocks[0].status == .done)
        #expect(state.blocks[0].sessions[0].summary == "loop ended")

        state.applyBlockSpawned(blockID: "b", sessionID: "s2", promptSent: "p", at: 0)
        state.applyBlockStopped(blockID: "b", at: 0)
        state.applyDecision(blockID: "b", decision: .needsInput(reason: "Claude asked a question"), at: 0)
        #expect(state.blocks[1].status == .stuck)
        #expect(state.blocks[1].stuckReason == "Claude asked a question")
        #expect(state.status == .pausedNeedsInput)
        #expect(state.needsAttention)
        state.applyBlockStopped(blockID: "b", at: 1)
        #expect(state.blocks[1].status == .judging)
    }

    @Test func crashesFailTheBlockAndTheRunAndCloseSessions() {
        var state = start()
        state.applyBlockSpawned(blockID: "a", sessionID: "s1", promptSent: "p1", at: 0)
        state.applyBlockSpawned(blockID: "a", sessionID: "s2", promptSent: "p2", at: 1)
        state.applyBlockCrashed(blockID: "a", reason: "process exited 137", at: 99)
        #expect(state.blocks[0].status == .failed)
        #expect(state.blocks[0].failureReason == "process exited 137")
        #expect(state.blocks[0].sessions.map(\.endedAtMs) == [99, 99])
        #expect(state.status == .failed)
        #expect(state.endedAtMs == 99)
        var failed = start()
        failed.applyBlockSpawned(blockID: "a", sessionID: "s", promptSent: "p", at: 0)
        failed.applyDecision(blockID: "a", decision: .failed(reason: "gave up"), at: 5)
        #expect(failed.status == .failed && failed.blocks[0].failureReason == "gave up")
    }

    @Test func stopInterruptsEverythingUnfinished() {
        var state = start()
        succeed(&state, "a", at: 20)
        state.applyBlockSpawned(blockID: "b", sessionID: "session-b", promptSent: "p", at: 30)
        state.applyInterrupted(at: 500)
        #expect(state.status == .interrupted)
        #expect(state.endedAtMs == 500)
        #expect(state.blocks[0].status == .done && state.blocks[0].endedAtMs == 20)
        #expect(state.blocks[1].status == .interrupted && state.blocks[1].endedAtMs == 500)
        #expect(state.blocks[1].sessions[0].endedAtMs == 500)
        #expect(state.blocks[2].status == .interrupted && state.blocks[2].endedAtMs == nil)
    }

    @Test func resumeRestartsInterruptedBlocksKeepingWorkerSessions() {
        var state = start()
        succeed(&state, "a", at: 20)
        state.applyBlockSpawned(blockID: "b", sessionID: "session-b", promptSent: "p", at: 30)
        state.applyInterrupted(at: 500)
        state.applyResumeInterrupted()
        #expect(state.status == .running && state.endedAtMs == nil)
        #expect(state.blocks.map(\.status) == [.done, .pending, .pending])
        #expect(state.blocks[1].sessions.count == 1)
        #expect(state.nextPendingBlockID == "b")
    }

    @Test func resumeDropsSessionsOfKindsThatRestartFresh() {
        var state = start(Fixtures.workflow([Fixtures.pool()]))
        state.applyBlockSpawned(blockID: "pool", sessionID: "frozen-1", promptSent: "p", at: 0)
        state.applyBlockSpawned(blockID: "pool", sessionID: "frozen-2", promptSent: "p", at: 0)
        state.applyPoolOrchestrator(blockID: "pool", sessionID: "orch-old")
        state.applyInterrupted(at: 500)
        state.applyResumeInterrupted()
        #expect(state.blocks[0].status == .pending)
        #expect(state.blocks[0].sessions.isEmpty)
        #expect(state.blocks[0].orchestratorSessionID == nil)
    }

    @Test func rerunStartsOverButKeepsSubmittedTables() {
        let input = InputBlock(id: "in", name: "Rows", message: "Fill", columns: [InputColumn(key: "site", label: "Site", kind: .text)], outputVar: "rows")
        var state = start(Fixtures.workflow([.input(input), .worker(Fixtures.worker("w"))]))
        state.name = "Named"
        state.applyPausedForPerson(blockID: "in", message: "Fill", at: 1)
        state.applyInputSubmitted(blockID: "in", rows: [InputRow(cells: [InputRow.Cell(key: "site", value: "a.com")])], at: 2)
        state.applyBlockSpawned(blockID: "w", sessionID: "s", promptSent: "p", at: 3)
        state.applyBlockCrashed(blockID: "w", reason: "boom", at: 4)
        state.applyRerunAll(at: 10)
        #expect(state.runID == "r1" && state.name == "Named" && state.cwd == "/work")
        #expect(state.status == .running && state.startedAtMs == 10)
        #expect(state.blocks[0].status == .done)
        #expect(state.variables == ["rows": #"{"site":"a.com"}"#])
        #expect(state.blocks[1].status == .pending && state.blocks[1].sessions.isEmpty)
    }

    @Test func loopResetClearsOutputsButKeepsHistory() {
        var state = start(Fixtures.workflow([Fixtures.script("produce", outputVar: "result"), .worker(Fixtures.worker("a"))]))
        state.applyStepStarted(blockID: "produce", at: 2)
        state.applyStepDone(blockID: "produce", output: "old", at: 3)
        state.setVariable("result", to: "old")
        succeed(&state, "a", summary: "old summary", at: 4)
        #expect(state.status == .completed)
        state.resetBlocksForLoopIteration(["produce", "a"])
        #expect(state.status == .running && state.endedAtMs == nil)
        #expect(state.blocks.map(\.status) == [.pending, .pending])
        #expect(state.blocks[0].output == nil && state.blocks[0].startedAtMs == 2)
        #expect(state.variables["result"] == nil)
        #expect(state.blocks[1].sessions.count == 1)
        state.applyBlocksSkipped(["a"], at: 5)
        #expect(state.blockOutputs.isEmpty)
    }
}
