public import Foundation

/// Where transcripts live and how usage is bucketed and priced.
public struct SessionIndexConfiguration: Sendable {
    /// Claude Code configuration directories; transcripts are read from each one's `projects` folder.
    public var claudeHomes: [URL]
    /// Codex home directory, or nil to skip Codex.
    public var codexHome: URL?
    /// Zone of the local days usage is bucketed by.
    public var timeZone: TimeZone
    /// File the index persists to between launches, or nil to keep it in memory only.
    public var cacheURL: URL?

    /// Creates a configuration.
    /// - Parameters:
    ///   - claudeHomes: Claude Code configuration directories.
    ///   - codexHome: Codex home, or nil.
    ///   - timeZone: Zone of the local days.
    ///   - cacheURL: Persistence file, or nil.
    public init(claudeHomes: [URL], codexHome: URL?, timeZone: TimeZone, cacheURL: URL?) {
        self.claudeHomes = claudeHomes
        self.codexHome = codexHome
        self.timeZone = timeZone
        self.cacheURL = cacheURL
    }

    /// The locations the CLIs use by default, honoring `CLAUDE_CONFIG_DIR` and `CODEX_HOME`.
    ///
    /// When `CLAUDE_CONFIG_DIR` points elsewhere, `~/.claude` is still read: sessions started before
    /// the variable was set stay visible.
    /// - Parameters:
    ///   - environment: Process environment.
    ///   - homeDirectory: The user's home.
    ///   - timeZone: Zone of the local days.
    ///   - cacheURL: Persistence file, or nil.
    public static func standard(
        environment: [String: String],
        homeDirectory: URL,
        timeZone: TimeZone,
        cacheURL: URL?
    ) -> SessionIndexConfiguration {
        let defaultClaude = homeDirectory.appendingPathComponent(".claude", isDirectory: true)
        var claudeHomes = [defaultClaude]
        if let custom = environment["CLAUDE_CONFIG_DIR"]?.trimmingCharacters(in: .whitespaces), !custom.isEmpty {
            let url = URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
            if url != defaultClaude.standardizedFileURL { claudeHomes.insert(url, at: 0) }
        }
        let codexHome: URL
        if let custom = environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespaces), !custom.isEmpty {
            codexHome = URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            codexHome = homeDirectory.appendingPathComponent(".codex", isDirectory: true)
        }
        return SessionIndexConfiguration(claudeHomes: claudeHomes, codexHome: codexHome, timeZone: timeZone, cacheURL: cacheURL)
    }
}
