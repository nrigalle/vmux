/// Resolves a vendor model id to the pricing key it is billed under.
///
/// A model matches a key when it equals the key or extends it with a release suffix
/// (`-latest`, `-YYYYMMDD`, `-YYYY-MM-DD`) optionally followed by `-`, `.` or `_` and more text.
/// Keys are tried longest first, so `claude-opus-5-5` never resolves to `claude-opus-5`
/// and an unknown sibling such as `claude-opus-5-9` resolves to nothing instead of a wrong rate.
struct ModelKeyMatcher: Sendable {
    private let keysLongestFirst: [String]

    init(keys: [String]) {
        keysLongestFirst = keys.sorted { $0.utf8.count > $1.utf8.count }
    }

    /// The pricing key for `model`, or nil when no key matches exactly or through a release suffix.
    func key(for model: String) -> String? {
        let modelBytes = Array(model.utf8)
        for key in keysLongestFirst {
            let keyBytes = Array(key.utf8)
            guard modelBytes.starts(with: keyBytes) else { continue }
            if modelBytes.count == keyBytes.count || isReleaseSuffix(modelBytes[keyBytes.count...]) {
                return key
            }
        }
        return nil
    }

    /// Whether `suffix` is `-latest`, `-` + 8 digits, or `-YYYY-MM-DD`, ending the id or followed by a separator.
    private func isReleaseSuffix(_ suffix: ArraySlice<UInt8>) -> Bool {
        guard suffix.first == UInt8(ascii: "-") else { return false }
        let body = suffix.dropFirst()
        for pattern in Self.releasePatterns where matches(pattern, at: body) {
            let rest = body.dropFirst(pattern.count)
            guard let next = rest.first else { return true }
            if next == UInt8(ascii: "-") || next == UInt8(ascii: ".") || next == UInt8(ascii: "_") { return true }
        }
        return false
    }

    /// Compares `bytes` with a pattern where `#` stands for any ASCII digit.
    private func matches(_ pattern: [UInt8], at bytes: ArraySlice<UInt8>) -> Bool {
        guard bytes.count >= pattern.count else { return false }
        for (expected, actual) in zip(pattern, bytes) {
            if expected == UInt8(ascii: "#") {
                guard actual >= UInt8(ascii: "0"), actual <= UInt8(ascii: "9") else { return false }
            } else if expected != actual {
                return false
            }
        }
        return true
    }

    private static let releasePatterns: [[UInt8]] = [
        Array("latest".utf8),
        Array("########".utf8),
        Array("####-##-##".utf8),
    ]
}
