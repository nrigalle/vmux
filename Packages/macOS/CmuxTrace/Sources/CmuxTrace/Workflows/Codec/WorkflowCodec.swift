public import Foundation

/// Reads and writes workflow files (schema version 1).
///
/// Reading rejects the whole workflow when the envelope, an agent or a block is invalid, and silently
/// drops invalid triggers. Writing produces two-space indented JSON with keys in a fixed order, so a
/// save round-trips to an equal workflow. `agents` and `judgeAgentId` are written only when set, so a
/// workflow without agents keeps the file shape it had before they existed.
public struct WorkflowCodec: Sendable {
    private let blocks = WorkflowBlockDecoder()
    private let blockEncoder = WorkflowBlockEncoder()
    private let triggers = WorkflowTriggerCodec()
    private let agents = WorkflowAgentCodec()

    /// Creates a codec.
    public init() {}

    /// The workflow in `value`, or nil when it is not a valid schema version 1 workflow.
    public func decode(_ value: JSONValue) -> Workflow? {
        guard let object = value.objectValue,
              object.number("schemaVersion") == Double(Workflow.schemaVersion),
              let id = object.string("id"), let name = object.string("name"),
              let createdAtMs = object.number("createdAtMs"), let updatedAtMs = object.number("updatedAtMs"),
              let rawBlocks = object.array("blocks"), let decodedAgents = agents.decode(object["agents"]),
              case let judge = object.nullableString("judgeAgentId"), !judge.isInvalid
        else { return nil }
        var decodedBlocks: [WorkflowBlock] = []
        for raw in rawBlocks {
            guard let block = blocks.decode(raw) else { return nil }
            decodedBlocks.append(block)
        }
        return Workflow(
            id: id,
            name: name,
            createdAtMs: createdAtMs,
            updatedAtMs: updatedAtMs,
            blocks: decodedBlocks,
            triggers: triggers.decode(object["triggers"]),
            agents: decodedAgents,
            judgeAgentID: judge.value
        )
    }

    /// The workflow in JSON `data`, or nil when the data is not JSON or not a valid workflow.
    public func decode(_ data: Data) -> Workflow? {
        guard let value = try? JSONParser().parse(data) else { return nil }
        return decode(value)
    }

    /// The JSON value of `workflow`.
    public func encode(_ workflow: Workflow) -> JSONValue {
        var object = JSONObject([
            ("schemaVersion", .number(Double(Workflow.schemaVersion))),
            ("id", .string(workflow.id)),
            ("name", .string(workflow.name)),
            ("createdAtMs", .number(workflow.createdAtMs)),
            ("updatedAtMs", .number(workflow.updatedAtMs)),
        ])
        if !workflow.agents.isEmpty { object["agents"] = agents.encode(workflow.agents) }
        if let judge = workflow.judgeAgentID { object["judgeAgentId"] = .string(judge) }
        object["blocks"] = .array(workflow.blocks.map(blockEncoder.encode))
        object["triggers"] = triggers.encode(workflow.triggers)
        return .object(object)
    }

    /// The file text of `workflow`: two-space indented JSON.
    public func encodedText(_ workflow: Workflow) -> String {
        JSONWriter().string(from: encode(workflow), style: .indented(2))
    }
}
