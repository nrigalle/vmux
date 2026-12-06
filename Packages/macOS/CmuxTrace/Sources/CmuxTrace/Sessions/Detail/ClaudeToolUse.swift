/// One `tool_use` block of a Claude Code assistant line: the tool, its call id and the inputs the
/// dashboard reads.
struct ClaudeToolUse: Decodable, Sendable {
    /// One text replacement an `Edit` or `MultiEdit` asks for.
    struct Replacement: Decodable, Sendable {
        /// Text replaced.
        let old: String
        /// Replacement text.
        let new: String
        /// Whether every occurrence is replaced (`replace_all`) rather than the first.
        let everywhere: Bool

        private enum CodingKeys: String, CodingKey {
            case old = "old_string"
            case new = "new_string"
            case everywhere = "replace_all"
        }

        init(from decoder: any Decoder) throws {
            let edit = try decoder.container(keyedBy: CodingKeys.self)
            old = (try? edit.decodeIfPresent(String.self, forKey: .old)) ?? ""
            new = (try? edit.decodeIfPresent(String.self, forKey: .new)) ?? ""
            everywhere = (try? edit.decodeIfPresent(Bool.self, forKey: .everywhere)) == true
        }
    }

    /// A change to a file that a call asks for.
    enum FileEdit {
        /// `Write`: the file's whole new text.
        case write(path: String, content: String)
        /// `Edit` or `MultiEdit`: replacements applied in order.
        case replace(path: String, replacements: [Replacement])
        /// `NotebookEdit`: one cell's source replaced.
        case notebook(path: String, oldSource: String, newSource: String)
    }

    /// The input naming what each tool acts on; any other tool is known by its first string input.
    private static let subjectKeys: [String: String] = [
        "Bash": "command",
        "Read": "file_path",
        "Edit": "file_path",
        "Write": "file_path",
        "MultiEdit": "file_path",
        "NotebookEdit": "notebook_path",
        "Grep": "pattern",
        "Glob": "pattern",
        "WebFetch": "url",
        "Task": "description",
        "Agent": "description",
    ]

    /// The call id its `tool_result` answers.
    let id: String?
    /// Tool name, such as `Bash` or `mcp__brain__brain_search`.
    let name: String
    /// String inputs by key.
    let input: ToolInputFields
    /// The replacements of an `Edit` (its input) or a `MultiEdit` (its `edits`), empty for other tools.
    private let replacements: [Replacement]

    private enum CodingKeys: String, CodingKey {
        case type, id, name, input
    }

    private enum InputKeys: String, CodingKey {
        case edits
    }

    /// Decodes a content block; throws unless it is a `tool_use` block with a tool name.
    init(from decoder: any Decoder) throws {
        let block = try decoder.container(keyedBy: CodingKeys.self)
        guard block.nonEmptyString(forKey: .type) == "tool_use", let name = block.nonEmptyString(forKey: .name) else {
            throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Not a tool call"))
        }
        self.name = name
        id = block.nonEmptyString(forKey: .id)
        input = (try? block.decode(ToolInputFields.self, forKey: .input)) ?? ToolInputFields()
        switch name {
        case "Edit":
            replacements = (try? block.decode(Replacement.self, forKey: .input)).map { [$0] } ?? []
        case "MultiEdit":
            let edits = try? block.nestedContainer(keyedBy: InputKeys.self, forKey: .input).decode([Replacement].self, forKey: .edits)
            replacements = edits ?? []
        default:
            replacements = []
        }
    }

    /// What the call acts on, when its decoded input tells: the command, path, pattern, URL or
    /// description of the tools that have one, else the only string input. Nil when several string
    /// inputs leave the first one to the order the model wrote them in.
    var subject: String? {
        if let key = Self.subjectKeys[name], let value = input.strings[key] { return value }
        return input.onlyString
    }

    /// The file change the call asks for, nil for tools that edit no file.
    var fileEdit: FileEdit? {
        let strings = input.strings
        switch name {
        case "Write":
            return strings["file_path"].map { .write(path: $0, content: strings["content"] ?? "") }
        case "Edit", "MultiEdit":
            return strings["file_path"].map { .replace(path: $0, replacements: replacements) }
        case "NotebookEdit":
            return strings["notebook_path"].map {
                .notebook(path: $0, oldSource: strings["old_source"] ?? "", newSource: strings["new_source"] ?? "")
            }
        default:
            return nil
        }
    }

    /// The first string input of call `id` in a parsed assistant line, in the order the model wrote it.
    static func firstStringInput(ofCall id: String?, in line: JSONValue) -> String {
        let blocks = line.objectValue?.object("message")?.array("content") ?? []
        let call = blocks.lazy.compactMap(\.objectValue).first { $0.string("type") == "tool_use" && $0.string("id") == id }
        return call?.object("input")?.firstString() ?? ""
    }
}
