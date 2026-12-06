import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

@Suite("Run presenter")
struct WorkflowRunPresenterTests {
    private func worker(_ id: String, _ name: String) -> WorkerBlock {
        WorkerBlock(id: id, name: name, prompt: "", model: .appDefault, effort: .medium)
    }

    private var workflow: Workflow {
        Workflow(id: "w", name: "Review", createdAtMs: 0, updatedAtMs: 0, blocks: [
            .worker(worker("draft", "Draft")),
            .parallel(ParallelBlock(
                id: "critics",
                name: "Three critics",
                workers: [worker("security", "Security"), worker("speed", "Performance"), worker("style", "Readability")],
                mergerGoal: "Merge",
                mergerModel: .appDefault
            )),
            .loop(LoopBlock(id: "again", name: "Again", loopBackToBlockID: "draft", goal: "Clean", maxIterations: 3, evaluatorModel: .appDefault)),
        ])
    }

    private func run(critics: [BlockStatus], reasons: [String?] = [], loopPasses: Int = 0) -> WorkflowRunState {
        let workers = zip(["security", "speed", "style"], critics).enumerated().map { index, pair in
            ParallelWorkerRun(workerBlockID: pair.0, status: pair.1, stuckReason: index < reasons.count ? reasons[index] : nil)
        }
        let loopSessions = (0..<loopPasses).map { BlockSessionRecord(sessionID: "l\($0)", iteration: $0, promptSent: "", startedAtMs: 0) }
        return WorkflowRunState(
            runID: "r",
            workflowID: "w",
            name: "Review",
            cwd: "/w",
            workflowSnapshot: workflow,
            startedAtMs: 0,
            endedAtMs: nil,
            status: .running,
            blocks: [
                BlockRun(blockID: "draft", status: .done),
                BlockRun(blockID: "critics", status: .running, parallel: ParallelRunState(workerRuns: workers)),
                BlockRun(blockID: "again", status: .pending, sessions: loopSessions),
            ],
            variables: [:]
        )
    }

    @Test func parallelProgressCountsWorkersByState() {
        let presenter = WorkflowRunPresenter(run: run(critics: [.running, .judging, .stuck], reasons: [nil, nil, "Which API version?"]))
        #expect(presenter.progressLine == "Three critics · 1 working · 1 judging · 1 needs you · Pass 1/3")
    }

    @Test func thePassCountsTheLoopsJudgedPasses() {
        let presenter = WorkflowRunPresenter(run: run(critics: [.running, .running, .running], loopPasses: 1))
        #expect(presenter.progressLine.hasSuffix("3 working · Pass 2/3"))
    }

    @Test func questionsNameTheirAskerInGraphOrder() {
        let presenter = WorkflowRunPresenter(run: run(critics: [.stuck, .done, .stuck], reasons: ["Keep TLS 1.2?", nil, " "]))
        #expect(presenter.attention.map(\.asker) == ["Security", "Readability"])
        #expect(presenter.attention[0].question == "Keep TLS 1.2?")
        #expect(presenter.attention[0].target == .worker(parallelID: "critics", workerID: "security"))
        #expect(presenter.attention[1].question == "Waiting for your answer")
    }

    @Test func theRailIndentsAGroupsWorkersAndMerger() {
        let rows = WorkflowRunPresenter(run: run(critics: [.done, .running, .pending])).railRows
        #expect(rows.map(\.title) == ["Draft", "Three critics", "Security", "Performance", "Readability", "Merge results", "Again"])
        #expect(rows.map(\.level) == [0, 0, 1, 1, 1, 1, 0])
        #expect(rows.map(\.isGroup) == [false, true, false, false, false, false, false])
        #expect(rows.map(\.state) == [.done, .running, .done, .running, .pending, .pending, .pending])
    }

    @Test func aRunNeedingAPersonReadsAsNeedsYouInTheSidebar() {
        #expect(WorkflowGlyphState(run(critics: [.running, .stuck, .running])) == .needsYou)
        #expect(WorkflowGlyphState(run(critics: [.running, .running, .running])) == .running)
    }
}
