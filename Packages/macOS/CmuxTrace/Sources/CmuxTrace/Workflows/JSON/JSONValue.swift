/// A JSON value whose objects keep their keys in document order, as JavaScript's `JSON.parse` does.
///
/// Workflow files, run states and transcript lines are all read through this type so that lenient,
/// field-by-field decoding can follow the exact rules of the original TypeScript parser, and so that
/// re-serialized objects keep their key order.
public enum JSONValue: Sendable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)

    /// The string, when the value is one.
    public var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    /// The number, when the value is a finite one.
    public var numberValue: Double? {
        if case let .number(value) = self, value.isFinite { return value }
        return nil
    }

    /// The boolean, when the value is one.
    public var boolValue: Bool? {
        if case let .bool(value) = self { return value }
        return nil
    }

    /// The elements, when the value is an array.
    public var arrayValue: [JSONValue]? {
        if case let .array(value) = self { return value }
        return nil
    }

    /// The object, when the value is one (arrays are not objects here).
    public var objectValue: JSONObject? {
        if case let .object(value) = self { return value }
        return nil
    }

    /// Whether the value is `null`.
    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }
}
