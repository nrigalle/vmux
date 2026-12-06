/// Serializes a ``JSONValue`` the way `JSON.stringify(value, null, indent)` does.
///
/// Keys keep their order, strings escape only quotes, backslashes and control characters (other
/// characters stay literal), and numbers use JavaScript's formatting. Non-finite numbers become
/// `null`.
public struct JSONWriter: Sendable {
    /// Output layout.
    public enum Style: Sendable, Hashable {
        /// No whitespace at all.
        case compact
        /// One entry per line, indented by the given number of spaces per level.
        case indented(Int)
    }

    private let numbers = JavaScriptNumberFormatter()

    /// Creates a writer.
    public init() {}

    /// The JSON text of `value`.
    public func string(from value: JSONValue, style: Style = .compact) -> String {
        var output = ""
        write(value, style: style, level: 0, into: &output)
        return output
    }

    private func write(_ value: JSONValue, style: Style, level: Int, into output: inout String) {
        switch value {
        case .null:
            output += "null"
        case let .bool(flag):
            output += flag ? "true" : "false"
        case let .number(number):
            output += number.isFinite ? numbers.string(from: number) : "null"
        case let .string(text):
            writeString(text, into: &output)
        case let .array(elements):
            guard !elements.isEmpty else {
                output += "[]"
                return
            }
            output += "["
            for (index, element) in elements.enumerated() {
                if index > 0 { output += "," }
                newline(style: style, level: level + 1, into: &output)
                write(element, style: style, level: level + 1, into: &output)
            }
            newline(style: style, level: level, into: &output)
            output += "]"
        case let .object(object):
            guard !object.isEmpty else {
                output += "{}"
                return
            }
            output += "{"
            for (index, entry) in object.entries.enumerated() {
                if index > 0 { output += "," }
                newline(style: style, level: level + 1, into: &output)
                writeString(entry.key, into: &output)
                output += style == .compact ? ":" : ": "
                write(entry.value, style: style, level: level + 1, into: &output)
            }
            newline(style: style, level: level, into: &output)
            output += "}"
        }
    }

    private func newline(style: Style, level: Int, into output: inout String) {
        guard case let .indented(width) = style else { return }
        output += "\n" + String(repeating: " ", count: width * level)
    }

    private func writeString(_ text: String, into output: inout String) {
        output += "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": output += "\\\""
            case "\\": output += "\\\\"
            case "\u{08}": output += "\\b"
            case "\u{0C}": output += "\\f"
            case "\n": output += "\\n"
            case "\r": output += "\\r"
            case "\t": output += "\\t"
            default:
                if scalar.value < 0x20 {
                    let hex = String(scalar.value, radix: 16)
                    output += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    output.unicodeScalars.append(scalar)
                }
            }
        }
        output += "\""
    }
}
