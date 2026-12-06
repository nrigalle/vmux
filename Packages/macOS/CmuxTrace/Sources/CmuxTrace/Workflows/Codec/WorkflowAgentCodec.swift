/// Reads and writes a workflow's agents with the block rules: a missing field or a wrong type rejects
/// the agent (and so the whole workflow), unknown keys are ignored, and `permissionMode` may be null
/// or absent.
struct WorkflowAgentCodec: Sendable {
    /// The agents of `value`: none when absent (files written before agents existed); nil when any
    /// agent is invalid.
    func decode(_ value: JSONValue?) -> [WorkflowAgent]? {
        guard let value else { return [] }
        guard let items = value.arrayValue else { return nil }
        var agents: [WorkflowAgent] = []
        for item in items {
            guard let object = item.objectValue, let id = object.string("id"), let name = object.string("name"),
                  let provider = object.enumeration("provider", as: SessionProvider.self),
                  let model = object.string("model").flatMap(ModelChoice.init(rawValue:)),
                  let effort = object.enumeration("effort", as: EffortLevel.self),
                  case let mode = object.nullableString("permissionMode"), !mode.isInvalid
            else { return nil }
            var permissionMode: ClaudePermissionMode?
            if let raw = mode.value {
                guard let known = ClaudePermissionMode(rawValue: raw) else { return nil }
                permissionMode = known
            }
            agents.append(WorkflowAgent(id: id, name: name, provider: provider, model: model, effort: effort, permissionMode: permissionMode))
        }
        return agents
    }

    /// The JSON array of `agents`.
    func encode(_ agents: [WorkflowAgent]) -> JSONValue {
        .array(agents.map { agent in
            .object(JSONObject([
                ("id", .string(agent.id)), ("name", .string(agent.name)), ("provider", .string(agent.provider.rawValue)),
                ("model", .string(agent.model.rawValue)), ("effort", .string(agent.effort.rawValue)),
                ("permissionMode", agent.permissionMode.map { JSONValue.string($0.rawValue) } ?? .null),
            ]))
        })
    }
}
