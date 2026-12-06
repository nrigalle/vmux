/// Renaming a block whatever its kind.
extension WorkflowBlock {
    /// The same block under another name.
    public func renamed(_ name: String) -> WorkflowBlock {
        switch self {
        case var .worker(block): block.name = name; return .worker(block)
        case var .parallel(block): block.name = name; return .parallel(block)
        case var .loop(block): block.name = name; return .loop(block)
        case var .script(block): block.name = name; return .script(block)
        case var .http(block): block.name = name; return .http(block)
        case var .file(block): block.name = name; return .file(block)
        case var .condition(block): block.name = name; return .condition(block)
        case var .wait(block): block.name = name; return .wait(block)
        case var .reduce(block): block.name = name; return .reduce(block)
        case var .llm(block): block.name = name; return .llm(block)
        case var .evaluator(block): block.name = name; return .evaluator(block)
        case var .map(block): block.name = name; return .map(block)
        case var .pool(block): block.name = name; return .pool(block)
        case var .approval(block): block.name = name; return .approval(block)
        case var .input(block): block.name = name; return .input(block)
        case var .message(block): block.name = name; return .message(block)
        }
    }
}
