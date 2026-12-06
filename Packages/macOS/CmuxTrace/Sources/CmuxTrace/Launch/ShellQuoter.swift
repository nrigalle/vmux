import Foundation

/// Quotes arguments for POSIX shells (zsh, bash, sh; fish accepts the same form).
public struct ShellQuoter: Sendable {
    /// Creates a quoter.
    public init() {}

    /// `value` as one shell word: bare when it only holds safe characters, otherwise single-quoted
    /// with each `'` written as `'\''`.
    public func quote(_ value: String) -> String {
        if !value.isEmpty, value.unicodeScalars.allSatisfy(Self.isSafe) { return value }
        return "'" + value.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// A command line from an already-rendered executable word and raw arguments.
    public func commandLine(executable: String, arguments: [String]) -> String {
        ([executable] + arguments.map(quote)).joined(separator: " ")
    }

    /// Characters no POSIX shell interprets: letters, digits and `-_./:@%+=,`.
    private static func isSafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9", "-", "_", ".", "/", ":", "@", "%", "+", "=", ",": return true
        default: return false
        }
    }
}
