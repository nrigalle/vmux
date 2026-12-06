/// Reads one block from its JSON object with the workflow file's lenient-but-strict rules: a missing
/// required field or a wrong type rejects the block (and so the whole workflow), unknown keys are
/// ignored, `outputVar` and the agent references may be null or absent, and pool concurrency is
/// clamped instead of rejected.
struct WorkflowBlockDecoder: Sendable {
    /// The block, or nil when the value is not a valid block of a known kind.
    func decode(_ value: JSONValue) -> WorkflowBlock? {
        guard let object = value.objectValue, let kind = object.enumeration("kind", as: WorkflowBlockKind.self) else { return nil }
        switch kind {
        case .worker: return decodeWorker(object).map(WorkflowBlock.worker)
        case .parallel: return decodeParallel(object).map(WorkflowBlock.parallel)
        case .loop: return decodeLoop(object).map(WorkflowBlock.loop)
        case .script: return decodeScript(object).map(WorkflowBlock.script)
        case .http: return decodeHTTP(object).map(WorkflowBlock.http)
        case .file: return decodeFile(object).map(WorkflowBlock.file)
        case .condition: return decodeCondition(object).map(WorkflowBlock.condition)
        case .wait: return decodeWait(object).map(WorkflowBlock.wait)
        case .reduce: return decodeReduce(object).map(WorkflowBlock.reduce)
        case .llm: return decodeLLM(object).map(WorkflowBlock.llm)
        case .evaluator: return decodeEvaluator(object).map(WorkflowBlock.evaluator)
        case .map: return decodeMap(object).map(WorkflowBlock.map)
        case .pool: return decodePool(object).map(WorkflowBlock.pool)
        case .approval: return decodeApproval(object).map(WorkflowBlock.approval)
        case .input: return decodeInput(object).map(WorkflowBlock.input)
        case .message: return decodeMessage(object).map(WorkflowBlock.message)
        }
    }

    /// A worker, also used for the workers of a parallel block (whose `kind` is not checked).
    func decodeWorker(_ object: JSONObject) -> WorkerBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let prompt = object.string("prompt"),
              let model = model(object, "model"), let effort = object.enumeration("effort", as: EffortLevel.self),
              case let agent = object.nullableString("agentId"), !agent.isInvalid
        else { return nil }
        let restart = object["restartEachIteration"]?.boolValue == true
        return WorkerBlock(id: id, name: name, prompt: prompt, model: model, effort: effort, restartEachIteration: restart, agentID: agent.value)
    }

    private func decodeParallel(_ object: JSONObject) -> ParallelBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let mergerGoal = object.string("mergerGoal"),
              let mergerModel = model(object, "mergerModel"), let rawWorkers = object.array("workers"),
              case let mergerAgent = object.nullableString("mergerAgentId"), !mergerAgent.isInvalid
        else { return nil }
        var workers: [WorkerBlock] = []
        for raw in rawWorkers {
            guard let workerObject = raw.objectValue, let worker = decodeWorker(workerObject) else { return nil }
            workers.append(worker)
        }
        return ParallelBlock(id: id, name: name, workers: workers, mergerGoal: mergerGoal, mergerModel: mergerModel, mergerAgentID: mergerAgent.value)
    }

    private func decodeLoop(_ object: JSONObject) -> LoopBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let maxIterations = object.number("maxIterations"),
              let goal = object.string("goal"), let evaluatorModel = model(object, "evaluatorModel"),
              let target = object["loopBackToBlockId"],
              case let evaluatorAgent = object.nullableString("evaluatorAgentId"), !evaluatorAgent.isInvalid
        else { return nil }
        let loopBack: String?
        if target.isNull {
            loopBack = nil
        } else if let targetID = target.stringValue {
            loopBack = targetID
        } else {
            return nil
        }
        guard maxIterations.isJavaScriptInteger, maxIterations >= 1, maxIterations <= Double(Int.max) else { return nil }
        return LoopBlock(
            id: id,
            name: name,
            loopBackToBlockID: loopBack,
            goal: goal,
            maxIterations: Int(maxIterations),
            evaluatorModel: evaluatorModel,
            evaluatorAgentID: evaluatorAgent.value
        )
    }

    private func decodeScript(_ object: JSONObject) -> ScriptBlock? {
        guard let id = object.string("id"), let name = object.string("name"),
              let interpreter = object.enumeration("interpreter", as: ScriptBlock.Interpreter.self),
              let code = object.string("code"), case let outputVar = object.nullableString("outputVar"), !outputVar.isInvalid
        else { return nil }
        return ScriptBlock(id: id, name: name, interpreter: interpreter, code: code, outputVar: outputVar.value)
    }

    private func decodeHTTP(_ object: JSONObject) -> HTTPBlock? {
        guard let id = object.string("id"), let name = object.string("name"),
              let method = object.enumeration("method", as: HTTPBlock.Method.self), let url = object.string("url"),
              case let outputVar = object.nullableString("outputVar"), !outputVar.isInvalid,
              let rawHeaders = object.array("headers")
        else { return nil }
        var headers: [HTTPBlock.Header] = []
        for raw in rawHeaders {
            guard let header = raw.objectValue, let headerName = header.string("name"), let value = header.string("value") else { return nil }
            headers.append(HTTPBlock.Header(name: headerName, value: value))
        }
        // A body of another type reads as no body, as the original parser does.
        let body = object.string("body")
        return HTTPBlock(id: id, name: name, method: method, url: url, headers: headers, body: body, outputVar: outputVar.value)
    }

    private func decodeFile(_ object: JSONObject) -> FileBlock? {
        guard let id = object.string("id"), let name = object.string("name"),
              let operation = object.enumeration("operation", as: FileBlock.Operation.self),
              let path = object.string("path"), let content = object.string("content"),
              case let outputVar = object.nullableString("outputVar"), !outputVar.isInvalid
        else { return nil }
        return FileBlock(id: id, name: name, operation: operation, path: path, content: content, outputVar: outputVar.value)
    }

    private func decodeCondition(_ object: JSONObject) -> ConditionBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let expression = object.string("expression"),
              case let target = object.nullableString("skipToBlockId"), !target.isInvalid
        else { return nil }
        return ConditionBlock(id: id, name: name, expression: expression, skipToBlockID: target.value)
    }

    private func decodeWait(_ object: JSONObject) -> WaitBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let duration = object.number("durationMs"), duration >= 0
        else { return nil }
        return WaitBlock(id: id, name: name, durationMs: duration)
    }

    private func decodeReduce(_ object: JSONObject) -> ReduceBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let inputVar = object.string("inputVar"),
              let mode = object.enumeration("mode", as: ReduceBlock.Mode.self), let separator = object.string("separator"),
              let mergerGoal = object.string("mergerGoal"), let mergerModel = model(object, "mergerModel"),
              case let outputVar = object.nullableString("outputVar"), !outputVar.isInvalid,
              case let mergerAgent = object.nullableString("mergerAgentId"), !mergerAgent.isInvalid
        else { return nil }
        return ReduceBlock(
            id: id, name: name, inputVar: inputVar, mode: mode, separator: separator,
            mergerGoal: mergerGoal, mergerModel: mergerModel, outputVar: outputVar.value, mergerAgentID: mergerAgent.value
        )
    }

    private func decodeLLM(_ object: JSONObject) -> LLMBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let prompt = object.string("prompt"),
              let model = model(object, "model"), let effort = object.enumeration("effort", as: EffortLevel.self),
              case let outputVar = object.nullableString("outputVar"), !outputVar.isInvalid,
              case let agent = object.nullableString("agentId"), !agent.isInvalid
        else { return nil }
        return LLMBlock(id: id, name: name, prompt: prompt, model: model, effort: effort, outputVar: outputVar.value, agentID: agent.value)
    }

    private func decodeEvaluator(_ object: JSONObject) -> EvaluatorBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let goal = object.string("goal"),
              let evaluatorModel = model(object, "evaluatorModel"),
              case let evaluatorAgent = object.nullableString("evaluatorAgentId"), !evaluatorAgent.isInvalid
        else { return nil }
        return EvaluatorBlock(id: id, name: name, goal: goal, evaluatorModel: evaluatorModel, evaluatorAgentID: evaluatorAgent.value)
    }

    private func decodeMap(_ object: JSONObject) -> MapBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let listVar = object.string("listVar"),
              let itemVar = object.string("itemVar"), let prompt = object.string("prompt"),
              let model = model(object, "model"), let effort = object.enumeration("effort", as: EffortLevel.self),
              case let outputVar = object.nullableString("outputVar"), !outputVar.isInvalid,
              case let agent = object.nullableString("agentId"), !agent.isInvalid
        else { return nil }
        return MapBlock(
            id: id, name: name, listVar: listVar, itemVar: itemVar, prompt: prompt,
            model: model, effort: effort, outputVar: outputVar.value, agentID: agent.value
        )
    }

    private func decodePool(_ object: JSONObject) -> PoolBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let listVar = object.string("listVar"),
              let itemVar = object.string("itemVar"), let concurrency = object.number("concurrency"),
              let prompt = object.string("prompt"), let model = model(object, "model"),
              let effort = object.enumeration("effort", as: EffortLevel.self),
              case let outputVar = object.nullableString("outputVar"), !outputVar.isInvalid,
              case let agent = object.nullableString("agentId"), !agent.isInvalid
        else { return nil }
        return PoolBlock(
            id: id, name: name, listVar: listVar, itemVar: itemVar,
            concurrency: PoolBlock.clampedConcurrency(concurrency),
            prompt: prompt, model: model, effort: effort, outputVar: outputVar.value, agentID: agent.value
        )
    }

    private func decodeApproval(_ object: JSONObject) -> ApprovalBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let message = object.string("message") else { return nil }
        return ApprovalBlock(id: id, name: name, message: message)
    }

    private func decodeInput(_ object: JSONObject) -> InputBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let message = object.string("message"),
              case let outputVar = object.nullableString("outputVar"), !outputVar.isInvalid,
              let rawColumns = object.array("columns")
        else { return nil }
        var columns: [InputColumn] = []
        for raw in rawColumns {
            guard let column = raw.objectValue, let key = column.string("key"), let label = column.string("label"),
                  let kind = column.enumeration("type", as: InputColumn.Kind.self)
            else { return nil }
            let options = column.array("options")?.compactMap(\.stringValue) ?? []
            let isRequired = column["required"]?.boolValue == true
            columns.append(InputColumn(key: key, label: label, kind: kind, options: options, isRequired: isRequired, help: column.string("help")))
        }
        return InputBlock(id: id, name: name, message: message, columns: columns, outputVar: outputVar.value)
    }

    /// A message: `waitsForReply` defaults to true when absent, `goal` and `outputVar` may be null.
    private func decodeMessage(_ object: JSONObject) -> MessageBlock? {
        guard let id = object.string("id"), let name = object.string("name"), let target = object.string("targetAgentId"),
              let text = object.string("text"),
              case let goal = object.nullableString("goal"), !goal.isInvalid,
              case let outputVar = object.nullableString("outputVar"), !outputVar.isInvalid
        else { return nil }
        let waits = object["waitsForReply"]
        guard waits == nil || waits?.boolValue != nil else { return nil }
        return MessageBlock(
            id: id,
            name: name,
            targetAgentID: target,
            text: text,
            waitsForReply: waits?.boolValue ?? true,
            goal: goal.value,
            outputVar: outputVar.value
        )
    }

    /// A model field: any non-empty string.
    private func model(_ object: JSONObject, _ key: String) -> ModelChoice? {
        object.string(key).flatMap(ModelChoice.init(rawValue:))
    }
}
