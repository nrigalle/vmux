public import Foundation

/// New blocks and agents as the editor inserts them: Claude Trace's defaults and fresh ids.
public struct WorkflowBlockTemplate: Sendable {
    /// Creates the template.
    public init() {}

    /// A new block of `kind`.
    /// - Parameters:
    ///   - kind: The block to make.
    ///   - now: Creation time, part of each id.
    ///   - random: Numbers in `0..<1`, one per id the block needs.
    public func block(_ kind: WorkflowBlockKind, now: Date, random: () -> Double) -> WorkflowBlock {
        let model = ModelChoice.appDefault
        func id(_ prefix: String) -> String { blockID(prefix, now: now, random: random()) }
        switch kind {
        case .worker:
            return .worker(worker(named: "New worker", id: id("worker")))
        case .parallel:
            return .parallel(ParallelBlock(
                id: id("parallel"),
                name: "Parallel split",
                workers: [worker(named: "Worker 1", id: id("worker")), worker(named: "Worker 2", id: id("worker"))],
                mergerGoal: "Combine the parallel outputs into a single coherent summary.",
                mergerModel: model
            ))
        case .loop:
            return .loop(LoopBlock(id: id("loop"), name: "Loop", loopBackToBlockID: nil, goal: "", maxIterations: 5, evaluatorModel: model))
        case .script:
            return .script(ScriptBlock(id: id("script"), name: "Script", interpreter: .bash, code: "", outputVar: nil))
        case .http:
            return .http(HTTPBlock(id: id("http"), name: "HTTP request", method: .get, url: "", headers: [], body: nil, outputVar: nil))
        case .file:
            return .file(FileBlock(id: id("file"), name: "File", operation: .write, path: "", content: "", outputVar: nil))
        case .condition:
            return .condition(ConditionBlock(id: id("condition"), name: "Condition", expression: "", skipToBlockID: nil))
        case .wait:
            return .wait(WaitBlock(id: id("wait"), name: "Wait", durationMs: 1_000))
        case .reduce:
            return .reduce(ReduceBlock(
                id: id("reduce"),
                name: "Reduce",
                inputVar: "",
                mode: .concat,
                separator: "\n",
                mergerGoal: "Combine the inputs into one coherent result.",
                mergerModel: model,
                outputVar: nil
            ))
        case .llm:
            return .llm(LLMBlock(id: id("llm"), name: "LLM call", prompt: "", model: model, effort: .medium, outputVar: nil))
        case .evaluator:
            return .evaluator(EvaluatorBlock(id: id("evaluator"), name: "Evaluator", goal: "", evaluatorModel: model))
        case .map:
            return .map(MapBlock(
                id: id("map"),
                name: "Map",
                listVar: "",
                itemVar: "item",
                prompt: "Process this item: ${vars.item}",
                model: model,
                effort: .medium,
                outputVar: nil
            ))
        case .pool:
            return .pool(PoolBlock(
                id: id("pool"),
                name: "Worker pool",
                listVar: "",
                itemVar: "item",
                concurrency: 4,
                prompt: "Process this item: ${vars.item}",
                model: model,
                effort: .medium,
                outputVar: nil
            ))
        case .approval:
            return .approval(ApprovalBlock(id: id("approval"), name: "Approval", message: "Review the results so far, then continue."))
        case .input:
            return .input(InputBlock(
                id: id("input"),
                name: "Input table",
                message: "Fill in the table to start the run.",
                columns: [InputColumn(key: "item", label: "Item", kind: .text, isRequired: true)],
                outputVar: "rows"
            ))
        case .message:
            return .message(MessageBlock(id: id("message"), name: "Send message", targetAgentID: "", text: ""))
        }
    }

    /// A new agent: Claude on the app's default model, Codex on the account's, both at medium effort.
    /// - Parameters:
    ///   - name: Display name.
    ///   - provider: Claude Code or Codex.
    ///   - now: Creation time, part of the id.
    ///   - random: A number in `0..<1` for the id.
    public func agent(named name: String, provider: SessionProvider, now: Date, random: Double) -> WorkflowAgent {
        WorkflowAgent(
            id: blockID("agent", now: now, random: random),
            name: name,
            provider: provider,
            model: provider == .claude ? .appDefault : .accountDefault,
            effort: .medium
        )
    }

    /// A new parallel worker.
    public func worker(named name: String, now: Date, random: Double) -> WorkerBlock {
        worker(named: name, id: blockID("worker", now: now, random: random))
    }

    private func worker(named name: String, id: String) -> WorkerBlock {
        WorkerBlock(id: id, name: name, prompt: "", model: .appDefault, effort: .medium)
    }

    /// `prefix-<time in base 36>-<random in base 36>`, Claude Trace's id shape.
    private func blockID(_ prefix: String, now: Date, random: Double) -> String {
        let time = String(Int64((now.timeIntervalSince1970 * 1_000).rounded(.down)), radix: 36)
        let suffix = String(Int64((random * 100_000).rounded(.down)), radix: 36)
        return "\(prefix)-\(time)-\(suffix)"
    }
}
