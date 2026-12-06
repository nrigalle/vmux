/// The agent CLI that wrote a session.
public enum SessionProvider: String, Sendable, Hashable, Codable, CaseIterable {
    /// Claude Code, transcripts under `~/.claude/projects`.
    case claude
    /// Codex CLI, rollouts under `~/.codex/sessions`.
    case codex
}
