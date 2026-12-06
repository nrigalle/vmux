/// What started a Codex thread, from `session_meta.payload.source`.
public enum CodexSessionSource: String, Sendable, Hashable, Codable {
    /// The interactive terminal client.
    case cli
    /// The IDE extension.
    case vscode
    /// `codex exec`, non-interactive.
    case exec
    /// The MCP server.
    case mcp
    /// The desktop app.
    case desktop
    /// A thread spawned by another thread; its usage belongs to the parent.
    case subagent
    /// A value this app does not know.
    case unknown

    /// Whether the thread is one a person started and can resume from a terminal.
    public var isInteractiveRoot: Bool {
        self == .cli || self == .vscode
    }

    /// Maps the string form of the field.
    init(rawSource: String) {
        self = Self(rawValue: rawSource) ?? .unknown
    }
}
