/// Claude Code's `--permission-mode` values, also the permission choice of Codex launches.
public enum ClaudePermissionMode: String, Sendable, Hashable, Codable, CaseIterable {
    /// Ask before edits; no flag is passed.
    case `default`
    /// Accept file edits automatically.
    case acceptEdits
    /// Plan without editing.
    case plan
    /// Let Claude decide when to ask.
    case auto
    /// Only run pre-approved tools.
    case dontAsk
    /// Skip every permission prompt.
    case bypassPermissions

    /// Claude Code arguments for this mode. Bypass uses `--dangerously-skip-permissions`, which
    /// also lets the person cycle back into bypass later in the session.
    public var claudeArguments: [String] {
        switch self {
        case .default: return []
        case .bypassPermissions: return ["--dangerously-skip-permissions"]
        case .acceptEdits, .plan, .auto, .dontAsk: return ["--permission-mode", rawValue]
        }
    }

    /// Codex arguments for this mode. Codex has no finer modes: bypass skips approvals and the
    /// sandbox, plan reads without writing and never asks, the others keep Codex's own defaults.
    public var codexArguments: [String] {
        switch self {
        case .bypassPermissions: return ["--dangerously-bypass-approvals-and-sandbox"]
        case .plan: return ["--sandbox", "read-only", "--ask-for-approval", "never"]
        case .default, .acceptEdits, .auto, .dontAsk: return []
        }
    }

    /// Codex's approval policy and sandbox for this mode, as its app server names them; nil keeps
    /// Codex's defaults.
    public var codexThreadPolicy: (approvalPolicy: String, sandbox: String)? {
        switch self {
        case .bypassPermissions: return ("never", "danger-full-access")
        case .plan: return ("never", "read-only")
        case .default, .acceptEdits, .auto, .dontAsk: return nil
        }
    }
}
