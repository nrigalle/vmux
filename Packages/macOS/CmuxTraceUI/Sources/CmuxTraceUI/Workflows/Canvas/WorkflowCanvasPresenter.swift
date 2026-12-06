import CmuxTrace
import Foundation

/// What each canvas node says: its name, then its kind while editing or its state during a run.
struct WorkflowCanvasPresenter {
    /// A node's text and look.
    struct Node: Equatable {
        let title: String
        let subtitle: String
        let state: WorkflowNodeState
    }

    let workflow: Workflow
    /// The run shown, nil while editing.
    let run: WorkflowRunState?
    let format: TraceFormat

    /// The node of a top-level block; a parallel block's node is its split.
    func node(for block: WorkflowBlock) -> Node {
        guard let run, let blockRun = run.blockRun(block.id) else {
            return Node(title: block.name, subtitle: definitionSubtitle(block), state: run == nil ? .idle : .pending)
        }
        let state = WorkflowNodeState(blockRun.status)
        return Node(title: block.name, subtitle: runSubtitle(state, block: block, run: blockRun), state: state)
    }

    /// A parallel worker's node.
    func worker(_ worker: WorkerBlock, in parallel: ParallelBlock) -> Node {
        guard let run else {
            return Node(title: worker.name, subtitle: runner(agentID: worker.agentID, model: worker.model), state: .idle)
        }
        guard let workerRun = run.blockRun(parallel.id)?.parallel?.workerRuns.first(where: { $0.workerBlockID == worker.id }) else {
            return Node(title: worker.name, subtitle: WorkflowNodeState.pending.word ?? "", state: .pending)
        }
        let state = WorkflowNodeState(workerRun.status)
        return Node(title: worker.name, subtitle: timed(state, start: workerRun.startedAtMs, end: workerRun.endedAtMs), state: state)
    }

    /// A parallel block's merger node.
    func merger(of parallel: ParallelBlock) -> Node {
        let title = String(localized: "trace.workflow.merger", defaultValue: "Merge results", bundle: .module)
        guard let run else {
            return Node(
                title: title,
                subtitle: String.localizedStringWithFormat(
                    String(localized: "trace.workflow.mergerModel", defaultValue: "Merger · %@", bundle: .module),
                    modelName(parallel.mergerModel)
                ),
                state: .idle
            )
        }
        guard let parallelRun = run.blockRun(parallel.id)?.parallel else {
            return Node(title: title, subtitle: WorkflowNodeState.pending.word ?? "", state: .pending)
        }
        let state = WorkflowNodeState(parallelRun.mergerStatus)
        let start = parallelRun.mergerSessions.first?.startedAtMs
        let end = parallelRun.mergerSessions.last?.endedAtMs
        return Node(title: title, subtitle: timed(state, start: start, end: end), state: state)
    }

    /// Start's line: its role while editing, the start time during a run.
    var startSubtitle: String {
        guard let run else {
            return String(localized: "trace.workflow.startSubtitle", defaultValue: "Workflow entry", bundle: .module)
        }
        return String.localizedStringWithFormat(
            String(localized: "trace.workflow.startedAt", defaultValue: "Started %@", bundle: .module),
            Date(timeIntervalSince1970: run.startedAtMs / 1_000).formatted(date: .omitted, time: .shortened)
        )
    }

    /// End's look during a run: done when the run completed, failed or interrupted when it stopped.
    var endState: WorkflowNodeState {
        switch run?.status {
        case nil: return .idle
        case .completed: return .done
        case .failed: return .failed
        case .interrupted: return .interrupted
        case .running, .pausedNeedsInput: return .pending
        }
    }

    /// Display name of a step's model.
    func modelName(_ model: ModelChoice) -> String {
        if model.isAccountDefault {
            return String(localized: "trace.newSession.accountDefault", defaultValue: "Account default", bundle: .module)
        }
        return AgentModelOption.claudeModels.first { $0.modelID == model.rawValue }?.displayName ?? model.rawValue
    }

    /// What runs a step: its agent's name and provider, or its own model.
    func runner(agentID: String?, model: ModelChoice) -> String {
        guard let agent = agentID.flatMap(workflow.agent(withID:)) else { return modelName(model) }
        return "\(agent.name) · \(agent.provider.displayName)"
    }

    private func definitionSubtitle(_ block: WorkflowBlock) -> String {
        let kind = WorkflowBlockStyle(kind: block.kind).name
        switch block {
        case let .worker(worker): return runner(agentID: worker.agentID, model: worker.model)
        case let .message(message): return messageSubtitle(message)
        case let .parallel(parallel):
            return String.localizedStringWithFormat(
                String(localized: "trace.workflow.workerCount", defaultValue: "%lld workers", bundle: .module),
                Int64(parallel.workers.count)
            )
        case let .loop(loop):
            return String.localizedStringWithFormat(
                String(localized: "trace.workflow.loopMax", defaultValue: "Loop · at most %lld times", bundle: .module),
                Int64(loop.maxIterations)
            )
        case let .script(script): return "\(kind) · \(script.interpreter.rawValue)"
        case let .http(http): return "HTTP · \(http.method.rawValue)"
        case let .file(file):
            return file.operation == .write
                ? String(localized: "trace.workflow.fileWrite", defaultValue: "Write a file", bundle: .module)
                : String(localized: "trace.workflow.fileRead", defaultValue: "Read a file", bundle: .module)
        case let .wait(wait): return "\(kind) · \(format.duration(wait.durationMs / 1_000))"
        case let .reduce(reduce):
            return reduce.mode == .concat
                ? String(localized: "trace.workflow.reduceJoin", defaultValue: "Reduce · join", bundle: .module)
                : "\(kind) · \(runner(agentID: reduce.mergerAgentID, model: reduce.mergerModel))"
        case let .llm(llm): return runner(agentID: llm.agentID, model: llm.model)
        case let .evaluator(evaluator): return "\(kind) · \(runner(agentID: evaluator.evaluatorAgentID, model: evaluator.evaluatorModel))"
        case let .map(map): return map.listVar.isEmpty ? kind : "\(kind) · \(map.listVar)"
        case let .pool(pool):
            return String.localizedStringWithFormat(
                String(localized: "trace.workflow.poolConcurrency", defaultValue: "Pool · %lld at a time", bundle: .module),
                Int64(pool.concurrency)
            )
        case let .input(input):
            return String.localizedStringWithFormat(
                String(localized: "trace.workflow.inputColumns", defaultValue: "Input · %lld columns", bundle: .module),
                Int64(input.columns.count)
            )
        case .condition, .approval: return kind
        }
    }

    /// `Draft's answer · Wait for reply`: what the message inserts and whether the run waits.
    private func messageSubtitle(_ message: MessageBlock) -> String {
        let inserted = workflow.blocks.first { message.text.contains("${blocks.\($0.id).output}") }
        let wait = message.waitsForReply
            ? String(localized: "trace.message.waitReply", defaultValue: "Wait for reply", bundle: .module)
            : String(localized: "trace.message.continue", defaultValue: "Continue immediately", bundle: .module)
        guard let inserted else { return wait }
        return String.localizedStringWithFormat(
            String(localized: "trace.message.answerOf", defaultValue: "%@'s answer", bundle: .module),
            inserted.name
        ) + " · " + wait
    }

    private func runSubtitle(_ state: WorkflowNodeState, block: WorkflowBlock, run: BlockRun) -> String {
        if case let .parallel(parallel) = block, state == .running, let workers = run.parallel?.workerRuns {
            return String.localizedStringWithFormat(
                String(localized: "trace.workflow.parallelProgress", defaultValue: "Running · %1$lld of %2$lld done", bundle: .module),
                Int64(workers.filter { $0.status == .done }.count),
                Int64(parallel.workers.count)
            )
        }
        if case .pool = block, state == .running, !run.sessions.isEmpty {
            return String.localizedStringWithFormat(
                String(localized: "trace.workflow.poolProgress", defaultValue: "Running · %lld items done", bundle: .module),
                Int64(run.sessions.filter { $0.verdict != nil }.count)
            )
        }
        return timed(state, start: run.startedAtMs, end: run.endedAtMs)
    }

    /// The state word, with the time taken once finished.
    private func timed(_ state: WorkflowNodeState, start: Double?, end: Double?) -> String {
        if state == .done, let start, let end {
            return String.localizedStringWithFormat(
                String(localized: "trace.workflow.doneIn", defaultValue: "Done in %@", bundle: .module),
                format.duration((end - start) / 1_000)
            )
        }
        return state.word ?? ""
    }
}
