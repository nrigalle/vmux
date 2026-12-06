/// A workflow or run id that is safe as a file or folder name on every platform.
///
/// At most 230 characters of letters, digits, `.`, `_` and `-`, starting with a letter or digit, not
/// ending with `.`, and not a Windows device name (`CON`, `PRN`, `AUX`, `NUL`, `COM1`…`COM9`,
/// `LPT1`…`LPT9`, alone or before a dot). Checking ids before touching the disk keeps a crafted id
/// from escaping the storage folders.
public struct WorkflowStorageKey: Sendable, Hashable {
    /// Longest id accepted.
    public static let maxLength = 230

    /// The validated id.
    public let rawValue: String

    /// Validates `rawValue`; nil when it is not a safe storage id.
    public init?(_ rawValue: String) {
        let scalars = Array(rawValue.unicodeScalars)
        guard let first = scalars.first, scalars.count <= Self.maxLength, first.isASCIILetter || first.isASCIIDigit,
              scalars.allSatisfy({ $0.isASCIILetter || $0.isASCIIDigit || $0 == "." || $0 == "_" || $0 == "-" }),
              scalars.last != "."
        else { return nil }
        let basename = rawValue.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?.uppercased() ?? ""
        let reserved: Set<String> = ["AUX", "CON", "NUL", "PRN"]
        if reserved.contains(basename) { return nil }
        if basename.count == 4, basename.hasPrefix("COM") || basename.hasPrefix("LPT"), let digit = basename.last, ("1"..."9").contains(digit) {
            return nil
        }
        self.rawValue = rawValue
    }
}
