extension KeyedDecodingContainer {
    /// A token count that tolerates absent keys, nulls, fractional numbers and wrong types, reading them as zero.
    ///
    /// Transcripts are written by tools this app does not control; one odd field must not drop a whole line.
    func count(forKey key: Key) -> Int {
        guard let value = try? decodeIfPresent(Double.self, forKey: key), value.isFinite, value > 0 else { return 0 }
        return value >= Double(Int.max) ? Int.max : Int(value)
    }

    /// A string value, or nil when the key is absent, null, empty or not a string.
    func nonEmptyString(forKey key: Key) -> String? {
        guard let value = try? decodeIfPresent(String.self, forKey: key), !value.isEmpty else { return nil }
        return value
    }
}
