extension JSONObject {
    /// The value of `key` when it is a string.
    func string(_ key: String) -> String? {
        self[key]?.stringValue
    }

    /// The value of `key` when it is a finite number.
    func number(_ key: String) -> Double? {
        self[key]?.numberValue
    }

    /// The value of `key` when it is an array.
    func array(_ key: String) -> [JSONValue]? {
        self[key]?.arrayValue
    }

    /// The value of `key` when it is an object.
    func object(_ key: String) -> JSONObject? {
        self[key]?.objectValue
    }

    /// The first value that is a string, in key order.
    func firstString() -> String? {
        entries.lazy.compactMap { $0.value.stringValue }.first
    }

    /// The value of `key` when it is a string naming a case of `T`.
    func enumeration<T: RawRepresentable>(_ key: String, as type: T.Type) -> T? where T.RawValue == String {
        string(key).flatMap(T.init(rawValue:))
    }

    /// A string that may also be null or absent.
    func nullableString(_ key: String) -> NullableField<String> {
        guard let value = self[key], !value.isNull else { return .none }
        guard let text = value.stringValue else { return .invalid }
        return .some(text)
    }

    /// A number that may also be null or absent.
    func nullableNumber(_ key: String) -> NullableField<Double> {
        guard let value = self[key], !value.isNull else { return .none }
        guard let number = value.numberValue else { return .invalid }
        return .some(number)
    }
}
