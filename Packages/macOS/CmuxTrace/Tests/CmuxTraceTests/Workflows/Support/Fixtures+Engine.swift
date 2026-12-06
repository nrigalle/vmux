@testable import CmuxTrace

/// Block builders for the engine suites.
extension Fixtures {
    static func named(_ id: String, _ name: String, prompt: String) -> WorkflowBlock {
        .worker(worker(id, name: name, prompt: prompt))
    }

    /// A Claude Code agent on Fable at high effort that accepts edits by itself.
    static let planner = WorkflowAgent(
        id: "planner",
        name: "Planner",
        provider: .claude,
        model: ModelChoice(rawValue: "claude-fable-5-1")!,
        effort: .high,
        permissionMode: .acceptEdits
    )

    /// A Codex agent at ultra effort with the engine's permission mode.
    static let coder = WorkflowAgent(id: "coder", name: "Coder", provider: .codex, model: ModelChoice(rawValue: "gpt-6-codex")!, effort: .ultra)

    static func agentWorker(_ id: String, _ name: String, prompt: String, agent: WorkflowAgent, restartsEachIteration: Bool = false) -> WorkflowBlock {
        .worker(WorkerBlock(
            id: id,
            name: name,
            prompt: prompt,
            model: sonnet,
            effort: .low,
            restartEachIteration: restartsEachIteration,
            agentID: agent.id
        ))
    }

    static func loop(_ id: String, backTo target: String, maxIterations: Int) -> WorkflowBlock {
        .loop(LoopBlock(id: id, name: "Repeat", loopBackToBlockID: target, goal: "Polish the draft", maxIterations: maxIterations, evaluatorModel: .judge))
    }

    static func fanOut(_ id: String = "par", workers: [String] = ["w1", "w2"], mergerGoal: String = "Combine the findings") -> WorkflowBlock {
        .parallel(ParallelBlock(
            id: id,
            name: "Fan out",
            workers: workers.map { worker($0, name: "Worker \($0)", prompt: "Task \($0) on ${vars.topic}") },
            mergerGoal: mergerGoal,
            mergerModel: .appDefault
        ))
    }

    static func llm(_ id: String, prompt: String, outputVar: String? = nil) -> WorkflowBlock {
        .llm(LLMBlock(id: id, name: "Ask", prompt: prompt, model: sonnet, effort: .high, outputVar: outputVar))
    }

    static func evaluator(_ id: String, goal: String) -> WorkflowBlock {
        .evaluator(EvaluatorBlock(id: id, name: "Gate", goal: goal, evaluatorModel: .judge))
    }

    static func reduce(_ id: String, mode: ReduceBlock.Mode, inputVar: String, outputVar: String?) -> WorkflowBlock {
        .reduce(ReduceBlock(
            id: id,
            name: "Reduce",
            inputVar: inputVar,
            mode: mode,
            separator: ", ",
            mergerGoal: "Merge ${vars.topic}",
            mergerModel: .appDefault,
            outputVar: outputVar
        ))
    }

    static func map(_ id: String, listVar: String, prompt: String, outputVar: String?) -> WorkflowBlock {
        .map(MapBlock(id: id, name: "Each", listVar: listVar, itemVar: "item", prompt: prompt, model: sonnet, effort: .low, outputVar: outputVar))
    }

    static func pool(_ id: String, listVar: String, concurrency: Int) -> WorkflowBlock {
        .pool(PoolBlock(
            id: id,
            name: "Drain",
            listVar: listVar,
            itemVar: "item",
            concurrency: concurrency,
            prompt: "Process ${vars.item}",
            model: sonnet,
            effort: .medium,
            outputVar: "results"
        ))
    }

    static func condition(_ id: String, expression: String, skipTo target: String?) -> WorkflowBlock {
        .condition(ConditionBlock(id: id, name: "Check", expression: expression, skipToBlockID: target))
    }

    static func wait(_ id: String, durationMs: Double) -> WorkflowBlock {
        .wait(WaitBlock(id: id, name: "Pause", durationMs: durationMs))
    }

    static func approval(_ id: String, message: String) -> WorkflowBlock {
        .approval(ApprovalBlock(id: id, name: "Sign off", message: message))
    }

    static func input(_ id: String, outputVar: String?) -> WorkflowBlock {
        .input(InputBlock(
            id: id,
            name: "Leads",
            message: "List the leads",
            columns: [
                InputColumn(key: "site", label: "Site", kind: .url, isRequired: true),
                InputColumn(key: "tier", label: "Tier", kind: .enum, options: ["gold", "silver"])
            ],
            outputVar: outputVar
        ))
    }

    static func http(_ id: String, url: String, outputVar: String?) -> WorkflowBlock {
        .http(HTTPBlock(
            id: id,
            name: "Call",
            method: .post,
            url: url,
            headers: [HTTPBlock.Header(name: "Authorization", value: "Bearer ${vars.token}")],
            body: "{\"id\":\"${vars.id}\"}",
            outputVar: outputVar
        ))
    }

    static func file(_ id: String, operation: FileBlock.Operation, path: String, content: String, outputVar: String?) -> WorkflowBlock {
        .file(FileBlock(id: id, name: "File", operation: operation, path: path, content: content, outputVar: outputVar))
    }

    static func scriptBlock(_ id: String, code: String, outputVar: String?) -> WorkflowBlock {
        .script(ScriptBlock(id: id, name: "Build", interpreter: .bash, code: code, outputVar: outputVar))
    }
}
