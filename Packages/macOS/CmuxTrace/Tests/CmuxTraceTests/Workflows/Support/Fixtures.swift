@testable import CmuxTrace

/// Workflow and run builders shared by the suites.
struct Fixtures {
    static let sonnet = ModelChoice(rawValue: "claude-sonnet-4-6")!

    static func worker(_ id: String, name: String = "Step", prompt: String = "Do the thing") -> WorkerBlock {
        WorkerBlock(id: id, name: name, prompt: prompt, model: sonnet, effort: .medium)
    }

    static func workflow(_ blocks: [WorkflowBlock], triggers: [WorkflowTrigger] = [], name: String = "My pipeline") -> Workflow {
        Workflow(id: "p1", name: name, createdAtMs: 1, updatedAtMs: 1, blocks: blocks, triggers: triggers)
    }

    static func threeStep() -> Workflow {
        workflow([
            .worker(worker("a", name: "Plan", prompt: "Plan the refactor")),
            .worker(worker("b", name: "Implement", prompt: "Apply the plan")),
            .worker(worker("c", name: "Verify", prompt: "Verify the result")),
        ], name: "Three step")
    }

    static func script(_ id: String, outputVar: String? = nil) -> WorkflowBlock {
        .script(ScriptBlock(id: id, name: "Build", interpreter: .bash, code: "echo hi", outputVar: outputVar))
    }

    static func parallel(_ id: String = "par", workers: [String] = ["w1", "w2"]) -> WorkflowBlock {
        .parallel(ParallelBlock(
            id: id,
            name: "Fan out",
            workers: workers.map { worker($0, name: "Worker \($0)") },
            mergerGoal: "Combine ${vars.topic}",
            mergerModel: .accountDefault
        ))
    }

    static func pool(_ id: String = "pool") -> WorkflowBlock {
        .pool(PoolBlock(
            id: id, name: "Drain", listVar: "rows", itemVar: "item", concurrency: 2,
            prompt: "Process ${vars.item}", model: .accountDefault, effort: .medium, outputVar: "results"
        ))
    }
}
