/// Condenses the tail of a Claude transcript into the text a judge reads.
///
/// Keeps the last ``maxLines`` non-blank lines; each becomes `type: text` with text blocks, tool calls
/// (`[tool: name {input…}]`) and tool results (`[tool result: …]`) cut to fixed lengths; lines that are
/// not JSON keep their first 200 characters. The joined digest keeps its last ``maxCharacters``.
/// Lengths are UTF-16 units, as in Claude Trace.
public struct ConversationDigest: Sendable {
    /// Transcript lines kept, counted from the end.
    public static let maxLines = 120
    /// Longest text kept per line.
    public static let maxEntryCharacters = 1_200
    /// Longest digest.
    public static let maxCharacters = 48_000

    let parser = JSONParser()
    let writer = JSONWriter()

    /// Creates a digest builder.
    public init() {}

    /// The digest of transcript lines, oldest first (the caller reads the file's last megabyte and drops
    /// the first partial line).
    public func digest(of lines: [String]) -> String {
        let kept = lines.filter { !$0.isJavaScriptBlank }.suffix(Self.maxLines)
        let entries = kept.map(entry).filter { !$0.isEmpty }
        let joined = entries.joined(separator: "\n")
        return joined.utf16Length > Self.maxCharacters ? joined.utf16Suffix(Self.maxCharacters) : joined
    }

    private func entry(_ line: String) -> String {
        guard let parsed = try? parser.parse(line) else { return line.utf16Prefix(200) }
        let record: JSONObject
        switch parsed {
        case let .object(object):
            record = object
        case .array:
            return "event"
        default:
            return line.utf16Prefix(200)
        }
        let type = record.string("type") ?? "event"
        let content = record.object("message")?["content"]
        if let text = content?.stringValue {
            return "\(type): \(text.utf16Prefix(Self.maxEntryCharacters))"
        }
        guard let blocks = content?.arrayValue else { return type }
        var parts: [String] = []
        for block in blocks {
            guard let object = block.objectValue else { continue }
            switch object.string("type") {
            case "text":
                if let text = object.string("text") { parts.append(text.utf16Prefix(Self.maxEntryCharacters)) }
            case "tool_use":
                let input = object["input"].flatMap { $0.isNull ? nil : $0 } ?? .object(JSONObject())
                parts.append("[tool: \(javaScriptString(object["name"])) \(writer.string(from: input).utf16Prefix(200))]")
            case "tool_result":
                let result = object["content"].flatMap { $0.isNull ? nil : $0 } ?? .string("")
                parts.append("[tool result: \(writer.string(from: result).utf16Prefix(300))]")
            default:
                continue
            }
        }
        return "\(type): \(parts.joined(separator: " ").utf16Prefix(Self.maxEntryCharacters))"
    }

    /// JavaScript's `String(value)` for a JSON value, with `undefined` for an absent one.
    func javaScriptString(_ value: JSONValue?) -> String {
        guard let value else { return "undefined" }
        switch value {
        case .null: return "null"
        case let .bool(flag): return flag ? "true" : "false"
        case let .number(number): return JavaScriptNumberFormatter().string(from: number)
        case let .string(text): return text
        case let .array(elements): return elements.map { $0.isNull ? "" : javaScriptString($0) }.joined(separator: ",")
        case .object: return "[object Object]"
        }
    }
}
