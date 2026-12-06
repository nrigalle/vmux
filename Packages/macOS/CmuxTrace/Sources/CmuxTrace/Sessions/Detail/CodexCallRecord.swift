/// A Codex `response_item` in which the model calls a tool: a `function_call` with JSON arguments, or
/// a `custom_tool_call` with free-form input such as a patch.
struct CodexCallRecord: Decodable, Sendable {
    let timestamp: String?
    /// `function_call`, `custom_tool_call`, or another item type.
    let type: String?
    let name: String?
    let callID: String?
    /// JSON text of a function call's arguments.
    let arguments: String?
    /// Free-form input of a custom tool call.
    let input: String?

    private enum CodingKeys: String, CodingKey {
        case timestamp, payload
    }

    private enum PayloadKeys: String, CodingKey {
        case type, name, arguments, input
        case callID = "call_id"
    }

    init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = root.nonEmptyString(forKey: .timestamp)
        let payload = try root.nestedContainer(keyedBy: PayloadKeys.self, forKey: .payload)
        type = payload.nonEmptyString(forKey: .type)
        name = payload.nonEmptyString(forKey: .name)
        callID = payload.nonEmptyString(forKey: .callID)
        arguments = payload.nonEmptyString(forKey: .arguments)
        input = payload.nonEmptyString(forKey: .input)
    }
}
