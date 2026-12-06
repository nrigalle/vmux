/// A field that may be null or absent, as opposed to present with the wrong type.
enum NullableField<Value> {
    /// Absent or `null`.
    case none
    /// Present with the expected type.
    case some(Value)
    /// Present with another type; the enclosing record is invalid.
    case invalid

    /// The value, nil when absent or null; call only after ruling out ``invalid``.
    var value: Value? {
        if case let .some(value) = self { return value }
        return nil
    }

    /// Whether the field is present with the wrong type.
    var isInvalid: Bool {
        if case .invalid = self { return true }
        return false
    }
}
