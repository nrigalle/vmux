import Foundation
import Testing
@testable import CmuxTrace

@Suite("Workflow editing")
struct WorkflowEditingTests {
    private let template = WorkflowBlockTemplate()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    private func block(_ kind: WorkflowBlockKind, _ random: Double) -> WorkflowBlock {
        var values = [random, random + 0.1, random + 0.2][...]
        return template.block(kind, now: now) { values.removeFirst() }
    }

    private func workflow(_ blocks: [WorkflowBlock]) -> Workflow {
        Workflow(id: "wf", name: "Flow", createdAtMs: 0, updatedAtMs: 0, blocks: blocks)
    }

    @Test func templatesUseClaudeTracesIdShapeAndDistinctWorkerIDs() {
        let worker = block(.worker, 0.5)
        #expect(worker.id == "worker-\(String(Int64(1_900_000_000_000), radix: 36))-\(String(50_000, radix: 36))")
        guard case let .parallel(parallel) = block(.parallel, 0.1) else {
            Issue.record("expected a parallel block")
            return
        }
        #expect(parallel.workers.map(\.name) == ["Worker 1", "Worker 2"])
        #expect(Set(parallel.workers.map(\.id)).count == 2)
        #expect(Set(WorkflowBlockKind.allCases.map { block($0, 0.3).kind }) == Set(WorkflowBlockKind.allCases))
    }

    @Test func insertClampsAndUpdateReplacesByID() {
        let first = block(.script, 0.1)
        let second = block(.wait, 0.2)
        var flow = workflow([first])
        flow.insert(second, at: 99)
        #expect(flow.blocks.map(\.id) == [first.id, second.id])
        flow.insert(block(.approval, 0.3), at: -4)
        #expect(flow.blocks.first?.kind == .approval)

        flow.update(second.renamed("Pause"))
        #expect(flow.block(withID: second.id)?.name == "Pause")
        let stranger = block(.file, 0.9)
        flow.update(stranger)
        #expect(flow.block(withID: stranger.id) == nil)
    }

    @Test func removingATargetClearsTheLoopsAndConditionsPointingAtIt() {
        let target = block(.worker, 0.1)
        guard case var .loop(loop) = block(.loop, 0.2), case var .condition(condition) = block(.condition, 0.3) else {
            Issue.record("expected loop and condition blocks")
            return
        }
        loop.loopBackToBlockID = target.id
        condition.skipToBlockID = target.id
        var flow = workflow([target, .loop(loop), .condition(condition)])
        flow.removeBlock(target.id)
        #expect(flow.blocks.count == 2)
        guard case let .loop(keptLoop)? = flow.block(withID: loop.id), case let .condition(keptCondition)? = flow.block(withID: condition.id) else {
            Issue.record("loop and condition must stay")
            return
        }
        #expect(keptLoop.loopBackToBlockID == nil)
        #expect(keptCondition.skipToBlockID == nil)
    }

    @Test func movingClampsToTheList() {
        let a = block(.script, 0.1), b = block(.wait, 0.2), c = block(.approval, 0.3)
        var flow = workflow([a, b, c])
        flow.moveBlock(a.id, by: 1)
        #expect(flow.blocks.map(\.id) == [b.id, a.id, c.id])
        flow.moveBlock(c.id, by: -10)
        #expect(flow.blocks.map(\.id) == [c.id, b.id, a.id])
        flow.moveBlock(a.id, by: 3)
        #expect(flow.blocks.map(\.id) == [c.id, b.id, a.id])
    }

    @Test func newAgentsGetAFreshIDAndTheirProvidersDefaults() {
        let claude = template.agent(named: "Planner", provider: .claude, now: now, random: 0.5)
        #expect(claude == WorkflowAgent(
            id: "agent-\(String(Int64(1_900_000_000_000), radix: 36))-\(String(50_000, radix: 36))",
            name: "Planner",
            provider: .claude,
            model: .appDefault,
            effort: .medium
        ))
        let codex = template.agent(named: "Coder", provider: .codex, now: now, random: 0.25)
        #expect(codex.model == .accountDefault)
        #expect(codex.provider == .codex)
        #expect(codex.id != claude.id)
        guard case let .message(message) = block(.message, 0.6) else {
            Issue.record("expected a message block")
            return
        }
        #expect(message.name == "Send message")
        #expect(message.waitsForReply)
        #expect(message.targetAgentID.isEmpty)
    }

    @Test func updatingAnAgentReplacesItOrAddsIt() {
        var flow = workflow([])
        let planner = WorkflowAgent(id: "planner", name: "Planner", provider: .claude, model: .appDefault, effort: .low)
        flow.updateAgent(planner)
        var renamed = planner
        renamed.name = "Lead"
        flow.updateAgent(renamed)
        flow.updateAgent(WorkflowAgent(id: "coder", name: "Coder", provider: .codex, model: .accountDefault, effort: .ultra))
        #expect(flow.agents.map(\.name) == ["Lead", "Coder"])
        #expect(flow.agent(withID: "planner") == renamed)
    }

    @Test func removingAnAgentSendsItsStepsBackToTheirInlineSettings() {
        var flow = AgentFileTests.agentWorkflow()
        let untouched = WorkflowBlock.worker(WorkerBlock(id: "keep", name: "Keep", prompt: "p", model: .appDefault, effort: .low, agentID: "planner"))
        flow.blocks.append(untouched)
        flow.removeAgent("coder")
        #expect(flow.agents.map(\.id) == ["planner"])
        #expect(flow.judgeAgentID == nil)
        #expect(flow.blocks.flatMap(\.agentIDs).allSatisfy { $0 == "planner" || $0.isEmpty })
        guard case let .message(ask)? = flow.block(withID: "ask"), case let .parallel(parallel)? = flow.block(withID: "par") else {
            Issue.record("expected the message and parallel blocks")
            return
        }
        #expect(ask.targetAgentID.isEmpty)
        #expect(parallel.workers.map(\.agentID) == [nil, nil])
        #expect(parallel.mergerAgentID == "planner")
        #expect(flow.block(withID: "keep") == untouched)
        var withoutJudge = AgentFileTests.agentWorkflow()
        withoutJudge.removeAgent("planner")
        #expect(withoutJudge.judgeAgentID == "coder")
    }

    @Test func everyKindCanBeRenamed() {
        for kind in WorkflowBlockKind.allCases {
            let renamed = block(kind, 0.4).renamed("Renamed \(kind.rawValue)")
            #expect(renamed.name == "Renamed \(kind.rawValue)")
            #expect(renamed.kind == kind)
        }
    }
}
