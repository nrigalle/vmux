import Testing
@testable import CmuxTrace

@Suite("Parallel blocks")
struct ParallelRunTests {
    private func start() -> WorkflowRunState {
        WorkflowRunState(starting: Fixtures.workflow([Fixtures.parallel(), Fixtures.script("after")]), runID: "r", startedAtMs: 0, cwd: "/w")
    }

    private func parallel(_ state: WorkflowRunState) -> ParallelRunState {
        state.blocks[0].parallel!
    }

    @Test func workersRunAndAreJudgedOneByOne() {
        var state = start()
        state.applyParallelWorkerSpawned(blockID: "par", workerID: "w1", sessionID: "s1", promptSent: "p1", at: 10)
        state.applyParallelWorkerSpawned(blockID: "par", workerID: "w2", sessionID: "s2", promptSent: "p2", at: 11)
        #expect(state.blocks[0].status == .running && state.blocks[0].startedAtMs == 10)
        state.applyParallelWorkerStopped(blockID: "par", workerID: "w1", at: 20)
        state.applyParallelWorkerOutput(blockID: "par", workerID: "w1", output: "w1 text")
        #expect(parallel(state).workerRuns[0].status == .judging)
        state.applyParallelWorkerDecision(blockID: "par", workerID: "w1", decision: .needsInput(reason: "which env?"), at: 21)
        #expect(state.blocks[0].status == .stuck)
        #expect(state.blocks[0].stuckReason == "w1: which env?")
        #expect(state.status == .running)
        #expect(state.needsAttention)

        state.applyParallelWorkerSpawned(blockID: "par", workerID: "w1", sessionID: "s1", promptSent: "", at: 30)
        #expect(parallel(state).workerRuns[0].sessions.count == 2)
        state.applyParallelWorkerStopped(blockID: "par", workerID: "w1", at: 31)
        state.applyParallelWorkerDecision(blockID: "par", workerID: "w1", decision: .success(summary: "w1 done"), at: 32)
        #expect(state.blocks[0].status == .running && state.blocks[0].stuckReason == nil)
        state.applyParallelWorkerStopped(blockID: "par", workerID: "w2", at: 33)
        state.applyParallelWorkerDecision(blockID: "par", workerID: "w2", decision: .success(summary: "w2 done"), at: 34)
        #expect(parallel(state).workerRuns.map(\.status) == [.done, .done])
    }

    @Test func theMergerMovesTheRun() {
        var state = start()
        state.applyMergerSpawned(blockID: "par", sessionID: "m1", promptSent: "merge", at: 40)
        #expect(parallel(state).mergerStatus == .running)
        state.applyMergerStopped(blockID: "par", at: 41)
        state.applyMergerOutput(blockID: "par", output: "merged text")
        #expect(parallel(state).mergerStatus == .judging)
        state.applyMergerDecision(blockID: "par", decision: .needsInput(reason: "confirm"), at: 42)
        #expect(state.status == .pausedNeedsInput && state.blocks[0].status == .stuck && parallel(state).mergerStuckReason == "confirm")
        state.applyMergerDecision(blockID: "par", decision: .success(summary: "merged"), at: 43)
        #expect(state.blocks[0].status == .done && state.status == .running)
        #expect(state.blockOutputs["par"] == "merged text")
        state.applyMergerDecision(blockID: "par", decision: .failed(reason: "bad merge"), at: 44)
        #expect(state.status == .failed && state.blocks[0].failureReason == "bad merge")
    }

    @Test func aWorkerCrashFailsTheBlockAndReportsTheRealReason() {
        var state = start()
        state.applyParallelWorkerSpawned(blockID: "par", workerID: "w1", sessionID: "s1", promptSent: "p", at: 1)
        state.applyParallelWorkerSpawned(blockID: "par", workerID: "w2", sessionID: "s2", promptSent: "p", at: 1)
        state.applyParallelWorkerCrashed(blockID: "par", workerID: "w2", reason: "The Claude process exited before finishing its turn.", at: 5)
        #expect(state.blocks[0].status == .failed)
        #expect(parallel(state).workerRuns[1].sessions[0].endedAtMs == 5)
        let reason = parallel(state).firstFailureReason() ?? "Run interrupted."
        state.applyBlockCrashed(blockID: "par", reason: reason, at: 6)
        #expect(state.blocks[0].failureReason == "The Claude process exited before finishing its turn.")
        #expect(parallel(state).workerRuns[0].status == .interrupted)
        #expect(parallel(state).mergerStatus == .interrupted)
        #expect(state.status == .failed)
    }

    @Test func interruptionReachesWorkersAndMerger() {
        var state = start()
        state.applyParallelWorkerSpawned(blockID: "par", workerID: "w1", sessionID: "s1", promptSent: "p", at: 1)
        state.applyInterrupted(at: 9)
        #expect(parallel(state).workerRuns.map(\.status) == [.interrupted, .interrupted])
        #expect(parallel(state).workerRuns.map(\.endedAtMs) == [9, nil])
        #expect(state.blocks[1].status == .interrupted)
    }

    @Test func loopResetReturnsWorkersToPending() {
        var state = start()
        state.applyParallelWorkerSpawned(blockID: "par", workerID: "w1", sessionID: "s1", promptSent: "p", at: 1)
        state.applyParallelWorkerDecision(blockID: "par", workerID: "w1", decision: .failed(reason: "x"), at: 2)
        state.resetBlocksForLoopIteration(["par"])
        #expect(parallel(state).workerRuns.map(\.status) == [.pending, .pending])
        #expect(parallel(state).workerRuns[0].sessions.count == 1)
        #expect(parallel(state).mergerStatus == .pending)
    }

    @Test func mergerPromptCarriesWorkerResults() {
        guard case let .parallel(block) = Fixtures.parallel() else { return }
        var state = start()
        state.applyParallelWorkerSpawned(blockID: "par", workerID: "w1", sessionID: "s1", promptSent: "p", at: 1)
        state.applyParallelWorkerOutput(blockID: "par", workerID: "w1", output: "full answer of w1")
        let context = InterpolationContext(workspace: "/w", variables: ["topic": "pricing"], blockOutputs: [:])
        let prompt = block.mergerPrompt(
            workerResults: block.workerResults(in: state.blocks[0]),
            interpolatedGoal: context.interpolate(block.mergerGoal, resolvesBareVariables: true)
        )
        #expect(prompt == "Merge the results of 2 parallel worker(s).\n\nWorker outputs:\n- Worker w1: full answer of w1\n- Worker w2: (no summary)\n\nMerger goal: Combine pricing")
    }
}
