/// One step of a workflow.
public enum WorkflowBlock: Sendable, Hashable {
    case worker(WorkerBlock)
    case parallel(ParallelBlock)
    case loop(LoopBlock)
    case script(ScriptBlock)
    case http(HTTPBlock)
    case file(FileBlock)
    case condition(ConditionBlock)
    case wait(WaitBlock)
    case reduce(ReduceBlock)
    case llm(LLMBlock)
    case evaluator(EvaluatorBlock)
    case map(MapBlock)
    case pool(PoolBlock)
    case approval(ApprovalBlock)
    case input(InputBlock)
    case message(MessageBlock)

    /// Block id, unique in the workflow.
    public var id: String {
        switch self {
        case let .worker(block): return block.id
        case let .parallel(block): return block.id
        case let .loop(block): return block.id
        case let .script(block): return block.id
        case let .http(block): return block.id
        case let .file(block): return block.id
        case let .condition(block): return block.id
        case let .wait(block): return block.id
        case let .reduce(block): return block.id
        case let .llm(block): return block.id
        case let .evaluator(block): return block.id
        case let .map(block): return block.id
        case let .pool(block): return block.id
        case let .approval(block): return block.id
        case let .input(block): return block.id
        case let .message(block): return block.id
        }
    }

    /// Display name.
    public var name: String {
        switch self {
        case let .worker(block): return block.name
        case let .parallel(block): return block.name
        case let .loop(block): return block.name
        case let .script(block): return block.name
        case let .http(block): return block.name
        case let .file(block): return block.name
        case let .condition(block): return block.name
        case let .wait(block): return block.name
        case let .reduce(block): return block.name
        case let .llm(block): return block.name
        case let .evaluator(block): return block.name
        case let .map(block): return block.name
        case let .pool(block): return block.name
        case let .approval(block): return block.name
        case let .input(block): return block.name
        case let .message(block): return block.name
        }
    }

    /// The block's kind.
    public var kind: WorkflowBlockKind {
        switch self {
        case .worker: return .worker
        case .parallel: return .parallel
        case .loop: return .loop
        case .script: return .script
        case .http: return .http
        case .file: return .file
        case .condition: return .condition
        case .wait: return .wait
        case .reduce: return .reduce
        case .llm: return .llm
        case .evaluator: return .evaluator
        case .map: return .map
        case .pool: return .pool
        case .approval: return .approval
        case .input: return .input
        case .message: return .message
        }
    }

    /// Variable the block writes its output to, or nil when it has none or cannot have one.
    public var outputVariable: String? {
        switch self {
        case let .script(block): return block.outputVar
        case let .http(block): return block.outputVar
        case let .file(block): return block.outputVar
        case let .reduce(block): return block.outputVar
        case let .llm(block): return block.outputVar
        case let .map(block): return block.outputVar
        case let .pool(block): return block.outputVar
        case let .input(block): return block.outputVar
        case let .message(block): return block.outputVar
        case .worker, .parallel, .loop, .condition, .wait, .evaluator, .approval: return nil
        }
    }
}
