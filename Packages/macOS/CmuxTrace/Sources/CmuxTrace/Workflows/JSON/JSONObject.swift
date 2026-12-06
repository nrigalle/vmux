/// A JSON object that remembers the order its keys were first defined in.
///
/// Setting an existing key replaces its value in place, and a duplicate key while parsing keeps the
/// first position with the last value, both as JavaScript objects do. Equality ignores key order,
/// like a structural comparison of two JavaScript objects.
public struct JSONObject: Sendable, Hashable {
    /// Keys in definition order.
    public private(set) var keys: [String] = []
    private var values: [String: JSONValue] = [:]

    /// Creates an empty object.
    public init() {}

    /// Creates an object from key-value pairs in order; a repeated key keeps its first position.
    /// - Parameter pairs: Entries in definition order.
    public init(_ pairs: [(String, JSONValue)]) {
        for (key, value) in pairs {
            self[key] = value
        }
    }

    /// The value for `key`, or nil when absent. Assigning nil removes the key.
    public subscript(key: String) -> JSONValue? {
        get { values[key] }
        set {
            if let newValue {
                if values.updateValue(newValue, forKey: key) == nil { keys.append(key) }
            } else if values.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }

    /// Entries in definition order.
    public var entries: [(key: String, value: JSONValue)] {
        keys.map { ($0, values[$0] ?? .null) }
    }

    /// Number of keys.
    public var count: Int { keys.count }

    /// Whether the object has no keys.
    public var isEmpty: Bool { keys.isEmpty }

    /// Whether `key` is present, whatever its value.
    public func contains(_ key: String) -> Bool {
        values[key] != nil
    }

    public static func == (lhs: JSONObject, rhs: JSONObject) -> Bool {
        lhs.values == rhs.values
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(values)
    }
}
