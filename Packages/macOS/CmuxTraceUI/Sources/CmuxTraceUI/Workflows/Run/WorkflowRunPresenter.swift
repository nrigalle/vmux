import CmuxTrace
import Foundation

/// Turns a run's state into its view: the step rail, the progress line and the questions waiting.
struct WorkflowRunPresenter {
    let run: WorkflowRunState
    /// Names an agent instance's line for a step, nil when the step has no agent.
    var agentLine: (WorkflowSelection, WorkflowGlyphState) -> String? = { _, _ in nil }

    private var workflow: Workflow { run.workflowSnapshot }

    /// Steps in graph order, a parallel group's workers and merger indented under it.
    var railRows: [WorkflowRunRailRow] {
        var rows: [WorkflowRunRailRow] = []
        for block in workflow.blocks {
            let blockRun = run.blockRun(block.id)
            let state = blockRun.map { WorkflowGlyphState($0.status) } ?? .pending
            if case let .parallel(parallel) = block {
                rows.append(WorkflowRunRailRow(id: block.id, title: block.name, detail: "", state: state, level: 0, isGroup: true, target: .block(block.id)))
                for worker in parallel.workers {
                    let workerRun = blockRun?.parallel?.workerRuns.first { $0.workerBlockID == worker.id }
                    let workerState = workerRun.map { WorkflowGlyphState($0.status) } ?? .pending
                    let target = WorkflowSelection.worker(parallelID: block.id, workerID: worker.id)
                    rows.append(WorkflowRunRailRow(
                        id: "\(block.id)/\(worker.id)",
                        title: worker.name,
                        detail: agentLine(target, workerState) ?? workerState.word,
                        state: workerState,
                        level: 1,
                        isGroup: false,
                        target: target
                    ))
                }
                let mergerState = blockRun?.parallel.map { WorkflowGlyphState($0.mergerStatus) } ?? .pending
                let merger = WorkflowSelection.merger(parallelID: block.id)
                rows.append(WorkflowRunRailRow(
                    id: "\(block.id)/merger",
                    title: String(localized: "trace.workflow.merger", defaultValue: "Merge results", bundle: .module),
                    detail: agentLine(merger, mergerState) ?? mergerState.word,
                    state: mergerState,
                    level: 1,
                    isGroup: false,
                    target: merger
                ))
            } else {
                let target = WorkflowSelection.block(block.id)
                rows.append(WorkflowRunRailRow(
                    id: block.id,
                    title: block.name,
                    detail: agentLine(target, state) ?? state.word,
                    state: state,
                    level: 0,
                    isGroup: false,
                    target: target
                ))
            }
        }
        return rows
    }

    /// Questions waiting on the person, in graph order.
    var attention: [WorkflowRunAttention] {
        var items: [WorkflowRunAttention] = []
        for block in workflow.blocks {
            guard let blockRun = run.blockRun(block.id) else { continue }
            if blockRun.status == .stuck {
                items.append(WorkflowRunAttention(target: .block(block.id), asker: block.name, question: question(blockRun.stuckReason)))
            }
            guard case let .parallel(parallel) = block, let parallelRun = blockRun.parallel else { continue }
            for workerRun in parallelRun.workerRuns where workerRun.status == .stuck {
                let name = parallel.workers.first { $0.id == workerRun.workerBlockID }?.name ?? workerRun.workerBlockID
                items.append(WorkflowRunAttention(
                    target: .worker(parallelID: block.id, workerID: workerRun.workerBlockID),
                    asker: name,
                    question: question(workerRun.stuckReason)
                ))
            }
            if parallelRun.mergerStatus == .stuck {
                items.append(WorkflowRunAttention(
                    target: .merger(parallelID: block.id),
                    asker: String(localized: "trace.workflow.merger", defaultValue: "Merge results", bundle: .module),
                    question: question(parallelRun.mergerStuckReason)
                ))
            }
        }
        return items
    }

    /// `Draft · Author working · Pass 1/3` for one agent, `Review · 3 working · 1 judging · 2 need you`
    /// for several; how the run ended once it has.
    var progressLine: String {
        switch run.status {
        case .completed: return WorkflowGlyphState.done.word
        case .failed: return WorkflowGlyphState.failed.word
        case .interrupted: return WorkflowGlyphState.stopped.word
        case .running, .pausedNeedsInput: break
        }
        guard let current = workflow.blocks.first(where: { block in
            run.blockRun(block.id).map { !$0.status.isTerminal } ?? true
        }) else { return WorkflowGlyphState.running.word }
        var parts = [current.name]
        let counts = stateCounts(of: current)
        if counts.total <= 1 {
            let state = run.blockRun(current.id).map { WorkflowGlyphState($0.status) } ?? .pending
            parts.append(agentLine(.block(current.id), state) ?? state.word)
        } else {
            if counts.working > 0 {
                parts.append(String.localizedStringWithFormat(String(localized: "trace.run.working", defaultValue: "%lld working", bundle: .module), Int64(counts.working)))
            }
            if counts.judging > 0 {
                parts.append(String.localizedStringWithFormat(String(localized: "trace.run.judging", defaultValue: "%lld judging", bundle: .module), Int64(counts.judging)))
            }
            if counts.needYou > 0 {
                parts.append(String.localizedStringWithFormat(String(localized: "trace.run.needYou", defaultValue: "%lld need you", bundle: .module), Int64(counts.needYou)))
            }
        }
        if let pass = pass(of: current) {
            parts.append(String.localizedStringWithFormat(
                String(localized: "trace.run.pass", defaultValue: "Pass %1$lld/%2$lld", bundle: .module),
                Int64(pass.current),
                Int64(pass.total)
            ))
        }
        return parts.joined(separator: " · ")
    }

    /// Workers of a step by state; a step without workers counts as one.
    private func stateCounts(of block: WorkflowBlock) -> (total: Int, working: Int, judging: Int, needYou: Int) {
        guard case .parallel = block, let parallel = run.blockRun(block.id)?.parallel else {
            return (1, 0, 0, 0)
        }
        let statuses = parallel.workerRuns.map(\.status) + [parallel.mergerStatus]
        return (
            parallel.workerRuns.count,
            statuses.filter { $0 == .running }.count,
            statuses.filter { $0 == .judging }.count,
            statuses.filter { $0 == .stuck }.count
        )
    }

    /// The loop pass `block` runs in: the loop's judged passes plus the current one, of its maximum.
    private func pass(of block: WorkflowBlock) -> (current: Int, total: Int)? {
        guard let index = workflow.index(ofBlock: block.id) else { return nil }
        for (loopIndex, candidate) in workflow.blocks.enumerated() where loopIndex >= index {
            guard case let .loop(loop) = candidate,
                  let start = loop.loopBackToBlockID.flatMap(workflow.index(ofBlock:)),
                  start <= index else { continue }
            let judged = run.blockRun(loop.id)?.sessions.count ?? 0
            return (min(judged + 1, loop.maxIterations), loop.maxIterations)
        }
        return nil
    }

    private func question(_ reason: String?) -> String {
        let text = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? String(localized: "trace.run.waitingOnYou", defaultValue: "Waiting for your answer", bundle: .module) : text
    }
}
