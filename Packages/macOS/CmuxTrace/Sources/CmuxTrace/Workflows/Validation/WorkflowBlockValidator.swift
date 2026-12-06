/// The per-block rules of ``WorkflowValidator``, with Claude Trace's exact messages.
struct WorkflowBlockValidator: Sendable {
    /// Whether `id` matches `^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`; `:` is refused so ids never collide
    /// with the engine's `block::sub` session keys.
    func isValidBlockID(_ id: String) -> Bool {
        let scalars = Array(id.unicodeScalars)
        guard let first = scalars.first, scalars.count <= 128, first.isASCIILetter || first.isASCIIDigit else { return false }
        return scalars.dropFirst().allSatisfy { $0.isASCIILetter || $0.isASCIIDigit || $0 == "." || $0 == "_" || $0 == "-" }
    }

    /// Errors of one top-level block, tagged with its id.
    func errors(in block: WorkflowBlock) -> [WorkflowValidationError] {
        var errors: [WorkflowValidationError] = []
        func add(_ code: WorkflowValidationCode, _ message: String) {
            errors.append(WorkflowValidationError(code: code, message: message, blockID: block.id))
        }
        func requireName(_ message: String) {
            if block.name.isJavaScriptBlank { add(.blockEmptyName, message) }
        }
        func checkOutput(_ outputVar: String?) {
            if let outputVar, !outputVar.isIdentifier {
                add(.invalidOutputVar, "Output variable name \"\(outputVar)\" must be a valid identifier (letters, digits, underscore).")
            }
        }

        switch block {
        case let .worker(worker):
            errors += workerErrors(worker, taggedWith: block.id)
        case let .parallel(parallel):
            requireName("Parallel block name is required.")
            if parallel.workers.isEmpty { add(.parallelNeedsWorker, "A Parallel block needs at least one parallel worker.") }
            if parallel.workers.count > ParallelBlock.maxWorkers {
                add(.parallelTooManyWorkers, "Parallel blocks support at most \(ParallelBlock.maxWorkers) simultaneous workers. Use a Worker pool for larger lists.")
            }
            if parallel.mergerGoal.isJavaScriptBlank {
                add(.mergerEmptyGoal, "Merger goal is required: describe what merging the parallel results should produce.")
            }
            var workerIDs = Set<String>()
            for worker in parallel.workers {
                if !isValidBlockID(worker.id) || worker.id == "_merger" {
                    add(.parallelInvalidWorkerID, "Parallel worker id \"\(worker.id)\" is invalid or reserved.")
                }
                if workerIDs.contains(worker.id) {
                    add(.parallelDuplicateWorkerID, "Parallel worker id \"\(worker.id)\" is duplicated.")
                }
                workerIDs.insert(worker.id)
                errors += workerErrors(worker, taggedWith: block.id)
            }
        case let .loop(loop):
            requireName("Loop block name is required.")
            if loop.maxIterations < 1 { add(.loopNeedsIterations, "Loop max iterations must be a positive integer.") }
            if loop.loopBackToBlockID == nil { add(.loopNeedsTarget, "Loop must point to an earlier block to loop back to.") }
            if loop.goal.isJavaScriptBlank {
                add(.loopEmptyGoal, "Loop goal is required: describe what the loop should achieve before it stops.")
            }
        case let .script(script):
            requireName("Script block name is required.")
            if script.code.isJavaScriptBlank { add(.scriptEmptyCode, "Script block needs code to run.") }
            checkOutput(script.outputVar)
        case let .http(http):
            requireName("HTTP block name is required.")
            if http.url.isJavaScriptBlank {
                add(.httpEmptyURL, "HTTP block needs a URL.")
            } else if !hasHTTPScheme(http.url), !http.url.contains("${") {
                add(.httpInvalidURL, "HTTP URL must start with http:// or https:// (or reference a variable).")
            }
            checkOutput(http.outputVar)
        case let .file(file):
            requireName("File block name is required.")
            if file.path.isJavaScriptBlank { add(.fileEmptyPath, "File block needs a path.") }
            checkOutput(file.outputVar)
        case let .condition(condition):
            requireName("Condition block name is required.")
            if condition.expression.isJavaScriptBlank { add(.conditionEmptyExpression, "Condition needs an expression to evaluate.") }
        case let .wait(wait):
            requireName("Wait block name is required.")
            if !wait.durationMs.isFinite || wait.durationMs < 0 {
                add(.waitInvalidDuration, "Wait duration must be a non-negative number of milliseconds.")
            }
        case let .reduce(reduce):
            requireName("Reduce block name is required.")
            if reduce.inputVar.isJavaScriptBlank { add(.reduceEmptyInput, "Reduce needs an input variable to combine.") }
            if reduce.mode == .llm, reduce.mergerGoal.isJavaScriptBlank { add(.mergerEmptyGoal, "LLM reduce needs a merger goal.") }
            checkOutput(reduce.outputVar)
        case let .llm(llm):
            requireName("LLM block name is required.")
            if llm.prompt.isJavaScriptBlank { add(.blockEmptyPrompt, "LLM block needs a prompt.") }
            errors += inlineEffortErrors(llm.effort, agentID: llm.agentID, taggedWith: block.id)
            checkOutput(llm.outputVar)
        case let .evaluator(evaluator):
            requireName("Evaluator block name is required.")
            if evaluator.goal.isJavaScriptBlank { add(.evaluatorEmptyGoal, "Evaluator needs a goal to judge against.") }
        case let .map(map):
            requireName("Map block name is required.")
            if map.listVar.isJavaScriptBlank { add(.mapEmptyList, "Map needs a list variable to iterate over.") }
            if !map.itemVar.isIdentifier { add(.mapInvalidItemVar, "Map item variable must be a valid identifier.") }
            if map.prompt.isJavaScriptBlank { add(.blockEmptyPrompt, "Map needs a prompt to run per item.") }
            errors += inlineEffortErrors(map.effort, agentID: map.agentID, taggedWith: block.id)
            checkOutput(map.outputVar)
        case let .pool(pool):
            requireName("Worker pool name is required.")
            if pool.listVar.isJavaScriptBlank { add(.poolEmptyList, "Worker pool needs a list of items to drain.") }
            if !pool.itemVar.isIdentifier { add(.poolInvalidItemVar, "Worker pool item variable must be a valid identifier.") }
            if pool.concurrency < PoolBlock.minConcurrency || pool.concurrency > PoolBlock.maxConcurrency {
                add(.poolInvalidConcurrency, "Worker pool concurrency must be a whole number between 1 and 20.")
            }
            if pool.prompt.isJavaScriptBlank { add(.blockEmptyPrompt, "Worker pool needs a prompt to run per item.") }
            errors += inlineEffortErrors(pool.effort, agentID: pool.agentID, taggedWith: block.id)
            checkOutput(pool.outputVar)
        case let .approval(approval):
            requireName("Approval block name is required.")
            if approval.message.isJavaScriptBlank { add(.blockEmptyPrompt, "Approval block needs a message.") }
        case let .message(message):
            requireName("Message block name is required.")
            if message.targetAgentID.isEmpty { add(.messageNeedsTarget, "Message block needs an agent to send to.") }
            if message.text.isJavaScriptBlank { add(.messageEmptyText, "Message block needs text to send.") }
            if let goal = message.goal, goal.isJavaScriptBlank {
                add(.messageEmptyGoal, "Message goal is empty: remove it or say what the reply must achieve.")
            }
            checkOutput(message.outputVar)
        case let .input(input):
            requireName("Input block name is required.")
            if input.message.isJavaScriptBlank { add(.blockEmptyPrompt, "Input block needs a message.") }
            if input.columns.isEmpty { add(.inputNoColumns, "Input block needs at least one column.") }
            var keys = Set<String>()
            for column in input.columns {
                if column.key.isJavaScriptBlank {
                    add(.inputColumnEmptyKey, "Every input column needs a key.")
                } else if !column.key.isIdentifier {
                    add(.inputColumnInvalidKey, "Input column key \"\(column.key)\" must be a valid identifier.")
                } else if keys.contains(column.key) {
                    add(.inputDuplicateColumnKey, "Duplicate input column key \"\(column.key)\".")
                }
                keys.insert(column.key)
                if column.label.isJavaScriptBlank { add(.inputColumnEmptyLabel, "Input column \"\(column.key)\" needs a label.") }
                if column.kind == .enum, column.options.isEmpty {
                    add(.inputEnumNeedsOptions, "Dropdown column \"\(column.label)\" needs at least one option.")
                }
            }
            checkOutput(input.outputVar)
        }
        return errors
    }

    private func workerErrors(_ worker: WorkerBlock, taggedWith blockID: String) -> [WorkflowValidationError] {
        var errors: [WorkflowValidationError] = []
        if worker.name.isJavaScriptBlank {
            errors.append(WorkflowValidationError(code: .blockEmptyName, message: "Block name is required.", blockID: blockID))
        }
        if worker.prompt.isJavaScriptBlank {
            errors.append(WorkflowValidationError(code: .blockEmptyPrompt, message: "Block prompt is required.", blockID: blockID))
        }
        return errors + inlineEffortErrors(worker.effort, agentID: worker.agentID, taggedWith: blockID)
    }

    /// A step without an agent runs Claude with its inline effort, which cannot be Codex's ultra; with
    /// an agent the inline effort is unused.
    private func inlineEffortErrors(_ effort: EffortLevel, agentID: String?, taggedWith blockID: String) -> [WorkflowValidationError] {
        guard agentID == nil, !effort.isSupported(by: .claude) else { return [] }
        return [WorkflowValidationError(code: .blockUnsupportedEffort, message: "\(effort.rawValue.capitalized) effort needs a Codex agent.", blockID: blockID)]
    }

    private func hasHTTPScheme(_ url: String) -> Bool {
        let lowered = url.prefix(8).lowercased()
        return lowered.hasPrefix("http://") || lowered.hasPrefix("https://")
    }
}
