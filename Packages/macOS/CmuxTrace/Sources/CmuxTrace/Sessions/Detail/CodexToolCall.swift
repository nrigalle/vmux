/// One Codex tool call: a call the model made, or a command, patch or MCP call that a code-mode script ran.
///
/// In code mode the model's only tool is `exec`, which runs a script; Codex records each command, patch
/// and MCP call the script makes as a completed item, so those items are the calls and the script is not.
struct CodexToolCall {
    /// Tool the model runs code-mode scripts with.
    private static let scriptTool = "exec"
    /// Shells whose `-c` or `-lc` script is the command a person recognizes.
    private static let shells: Set<Substring> = ["bash", "zsh", "sh", "dash", "fish"]

    /// `call_id` of a model call, item id of a script's call; nil when the rollout names neither.
    let id: String?
    /// Tool name as the agent called it, such as `exec_command`, `apply_patch` or `mcp__brain__brain_search`.
    let name: String
    /// What the call acts on: its command, the files it patches, else its first string argument. Nil
    /// when several string arguments of an MCP call leave the first one to the order they were written in.
    let subject: String?
    /// Files the call patches, paths as written.
    let changes: [ApplyPatchParser.FileChange]
    /// Whether the record itself says the call failed; a model call learns it from a later output.
    let failed: Bool

    /// Reads a model's call; nil for a code-mode script and for records that are not calls.
    init?(call record: CodexCallRecord) {
        guard let name = record.name else { return nil }
        // Function calls take JSON arguments; freeform tools, `apply_patch` among them, take their input as is.
        let arguments: JSONObject?
        switch record.type {
        case "function_call":
            arguments = record.arguments.flatMap { try? JSONParser().parse($0) }?.objectValue ?? JSONObject()
        case "custom_tool_call" where name != Self.scriptTool:
            arguments = nil
        default:
            return nil
        }
        if name == "apply_patch", let patch = arguments?.string("input") ?? record.input {
            let changes = ApplyPatchParser().files(inPatch: patch)
            self.init(id: record.callID, name: name, subject: Self.paths(of: changes), changes: changes, failed: false)
        } else {
            let subject = arguments.map { Self.subject(of: name, arguments: $0) } ?? record.input ?? ""
            self.init(id: record.callID, name: name, subject: subject, changes: [], failed: false)
        }
    }

    /// Reads a completed item; nil unless it is a command, a file change or an MCP call.
    init?(item record: CodexItemRecord) {
        let failed = record.status == "failed" || record.status == "declined"
        switch record.itemType {
        case "CommandExecution":
            let exitedWithError = (record.exitCode ?? 0) != 0
            self.init(id: record.id, name: "exec_command", subject: Self.script(of: record.command), changes: [], failed: failed || exitedWithError)
        case "FileChange":
            let changes = ApplyPatchParser().files(inChanges: record.changes)
            self.init(id: record.id, name: "apply_patch", subject: Self.paths(of: changes), changes: changes, failed: failed)
        case "McpToolCall":
            let name = "mcp__\(record.server ?? "")__\(record.tool ?? "")"
            self.init(id: record.id, name: name, subject: record.arguments.onlyString, changes: [], failed: failed)
        default:
            return nil
        }
    }

    private init(id: String?, name: String, subject: String?, changes: [ApplyPatchParser.FileChange], failed: Bool) {
        self.id = id
        self.name = name
        self.subject = subject
        self.changes = changes
        self.failed = failed
    }

    /// The first string argument of an MCP call item in its parsed line, in the order it was written.
    static func firstStringArgument(in line: JSONValue) -> String {
        line.objectValue?.object("payload")?.object("item")?.object("arguments")?.firstString() ?? ""
    }

    /// The command of the shell tools, else the first string argument.
    private static func subject(of name: String, arguments: JSONObject) -> String {
        let command: String?
        switch name {
        case "exec_command":
            command = arguments.string("cmd")
        case "shell":
            command = arguments.array("command").map { script(of: $0.compactMap(\.stringValue)) }
        case "shell_command":
            command = arguments.string("command")
        default:
            command = nil
        }
        return command ?? arguments.firstString() ?? ""
    }

    /// The script of a `<shell> -c <script>` command; any other command joined by spaces.
    private static func script(of command: [String]) -> String {
        if command.count == 3, command[1] == "-c" || command[1] == "-lc",
           let shell = command[0].split(separator: "/").last, shells.contains(shell) {
            return command[2]
        }
        return command.joined(separator: " ")
    }

    /// The patched paths on one line.
    private static func paths(of changes: [ApplyPatchParser.FileChange]) -> String {
        changes.map(\.path).joined(separator: ", ")
    }
}
