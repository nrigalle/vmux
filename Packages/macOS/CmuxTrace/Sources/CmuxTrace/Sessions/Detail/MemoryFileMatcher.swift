/// Tells the files that are agent memory apart from the project files a session edits.
///
/// Memory is what agents load into every session: `CLAUDE.md` and `AGENTS.md` in any folder, and the
/// files of Claude Code's per-project memory folder, `~/.claude/projects/<project>/memory/`.
struct MemoryFileMatcher: Sendable {
    /// Instruction files agents read from any folder of a project.
    private static let instructionFileNames: Set<Substring> = ["CLAUDE.md", "AGENTS.md"]

    /// Whether the file at `path` is agent memory.
    func matches(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        guard let name = components.last else { return false }
        if Self.instructionFileNames.contains(name) { return true }
        // `.claude/projects/<project>/memory/` followed by at least one more component.
        for index in components.indices.dropLast(4) where components[index] == ".claude" {
            if components[index + 1] == "projects", components[index + 3] == "memory" { return true }
        }
        return false
    }
}
