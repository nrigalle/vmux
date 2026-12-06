/// Writes a block as the JSON object workflow files store, keys in the order Claude Trace writes them.
/// Agent references are written only when set, so blocks without agents keep their earlier shape.
struct WorkflowBlockEncoder: Sendable {
    /// The JSON object of `block`.
    func encode(_ block: WorkflowBlock) -> JSONValue {
        switch block {
        case let .worker(worker):
            return encodeWorker(worker)
        case let .parallel(parallel):
            return withAgent(JSONObject([
                ("id", .string(parallel.id)), ("kind", .string("parallel")), ("name", .string(parallel.name)),
                ("mergerGoal", .string(parallel.mergerGoal)), ("mergerModel", .string(parallel.mergerModel.rawValue)),
                ("workers", .array(parallel.workers.map(encodeWorker))),
            ]), "mergerAgentId", parallel.mergerAgentID)
        case let .loop(loop):
            return withAgent(JSONObject([
                ("id", .string(loop.id)), ("kind", .string("loop")), ("name", .string(loop.name)),
                ("loopBackToBlockId", optional(loop.loopBackToBlockID)), ("goal", .string(loop.goal)),
                ("maxIterations", .number(Double(loop.maxIterations))), ("evaluatorModel", .string(loop.evaluatorModel.rawValue)),
            ]), "evaluatorAgentId", loop.evaluatorAgentID)
        case let .script(script):
            return .object(JSONObject([
                ("id", .string(script.id)), ("kind", .string("script")), ("name", .string(script.name)),
                ("interpreter", .string(script.interpreter.rawValue)), ("code", .string(script.code)),
                ("outputVar", optional(script.outputVar)),
            ]))
        case let .http(http):
            let headers = http.headers.map { JSONValue.object(JSONObject([("name", .string($0.name)), ("value", .string($0.value))])) }
            return .object(JSONObject([
                ("id", .string(http.id)), ("kind", .string("http")), ("name", .string(http.name)),
                ("method", .string(http.method.rawValue)), ("url", .string(http.url)), ("headers", .array(headers)),
                ("body", optional(http.body)), ("outputVar", optional(http.outputVar)),
            ]))
        case let .file(file):
            return .object(JSONObject([
                ("id", .string(file.id)), ("kind", .string("file")), ("name", .string(file.name)),
                ("operation", .string(file.operation.rawValue)), ("path", .string(file.path)),
                ("content", .string(file.content)), ("outputVar", optional(file.outputVar)),
            ]))
        case let .condition(condition):
            return .object(JSONObject([
                ("id", .string(condition.id)), ("kind", .string("condition")), ("name", .string(condition.name)),
                ("expression", .string(condition.expression)), ("skipToBlockId", optional(condition.skipToBlockID)),
            ]))
        case let .wait(wait):
            return .object(JSONObject([
                ("id", .string(wait.id)), ("kind", .string("wait")), ("name", .string(wait.name)),
                ("durationMs", .number(wait.durationMs)),
            ]))
        case let .reduce(reduce):
            return withAgent(JSONObject([
                ("id", .string(reduce.id)), ("kind", .string("reduce")), ("name", .string(reduce.name)),
                ("inputVar", .string(reduce.inputVar)), ("mode", .string(reduce.mode.rawValue)),
                ("separator", .string(reduce.separator)), ("mergerGoal", .string(reduce.mergerGoal)),
                ("mergerModel", .string(reduce.mergerModel.rawValue)), ("outputVar", optional(reduce.outputVar)),
            ]), "mergerAgentId", reduce.mergerAgentID)
        case let .llm(llm):
            return withAgent(JSONObject([
                ("id", .string(llm.id)), ("kind", .string("llm")), ("name", .string(llm.name)),
                ("prompt", .string(llm.prompt)), ("model", .string(llm.model.rawValue)),
                ("effort", .string(llm.effort.rawValue)), ("outputVar", optional(llm.outputVar)),
            ]), "agentId", llm.agentID)
        case let .evaluator(evaluator):
            return withAgent(JSONObject([
                ("id", .string(evaluator.id)), ("kind", .string("evaluator")), ("name", .string(evaluator.name)),
                ("goal", .string(evaluator.goal)), ("evaluatorModel", .string(evaluator.evaluatorModel.rawValue)),
            ]), "evaluatorAgentId", evaluator.evaluatorAgentID)
        case let .map(map):
            return withAgent(JSONObject([
                ("id", .string(map.id)), ("kind", .string("map")), ("name", .string(map.name)),
                ("listVar", .string(map.listVar)), ("itemVar", .string(map.itemVar)), ("prompt", .string(map.prompt)),
                ("model", .string(map.model.rawValue)), ("effort", .string(map.effort.rawValue)),
                ("outputVar", optional(map.outputVar)),
            ]), "agentId", map.agentID)
        case let .pool(pool):
            return withAgent(JSONObject([
                ("id", .string(pool.id)), ("kind", .string("pool")), ("name", .string(pool.name)),
                ("listVar", .string(pool.listVar)), ("itemVar", .string(pool.itemVar)),
                ("concurrency", .number(Double(pool.concurrency))), ("prompt", .string(pool.prompt)),
                ("model", .string(pool.model.rawValue)), ("effort", .string(pool.effort.rawValue)),
                ("outputVar", optional(pool.outputVar)),
            ]), "agentId", pool.agentID)
        case let .approval(approval):
            return .object(JSONObject([
                ("id", .string(approval.id)), ("kind", .string("approval")), ("name", .string(approval.name)),
                ("message", .string(approval.message)),
            ]))
        case let .input(input):
            return .object(JSONObject([
                ("id", .string(input.id)), ("kind", .string("input")), ("name", .string(input.name)),
                ("message", .string(input.message)), ("columns", .array(input.columns.map(encodeColumn))),
                ("outputVar", optional(input.outputVar)),
            ]))
        case let .message(message):
            return .object(JSONObject([
                ("id", .string(message.id)), ("kind", .string("message")), ("name", .string(message.name)),
                ("targetAgentId", .string(message.targetAgentID)), ("text", .string(message.text)),
                ("waitsForReply", .bool(message.waitsForReply)), ("goal", optional(message.goal)),
                ("outputVar", optional(message.outputVar)),
            ]))
        }
    }

    private func encodeWorker(_ worker: WorkerBlock) -> JSONValue {
        var object = JSONObject([
            ("id", .string(worker.id)), ("kind", .string("worker")), ("name", .string(worker.name)),
            ("prompt", .string(worker.prompt)), ("model", .string(worker.model.rawValue)),
            ("effort", .string(worker.effort.rawValue)),
        ])
        if worker.restartEachIteration { object["restartEachIteration"] = .bool(true) }
        return withAgent(object, "agentId", worker.agentID)
    }

    /// `object` with its agent reference under `key` when the block has one.
    private func withAgent(_ object: JSONObject, _ key: String, _ agentID: String?) -> JSONValue {
        var object = object
        if let agentID { object[key] = .string(agentID) }
        return .object(object)
    }

    private func encodeColumn(_ column: InputColumn) -> JSONValue {
        .object(JSONObject([
            ("key", .string(column.key)), ("label", .string(column.label)), ("type", .string(column.kind.rawValue)),
            ("options", .array(column.options.map(JSONValue.string))), ("required", .bool(column.isRequired)),
            ("help", optional(column.help)),
        ]))
    }

    private func optional(_ value: String?) -> JSONValue {
        value.map(JSONValue.string) ?? .null
    }
}
