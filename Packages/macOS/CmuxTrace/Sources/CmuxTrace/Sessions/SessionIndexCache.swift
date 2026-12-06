/// What the index persists between launches: every file's fold state and the Codex thread names.
///
/// Bucketed usage depends on the time zone, so a cache written in another zone is discarded.
/// ``currentVersion`` changes whenever a stored state changes shape or meaning.
struct SessionIndexCache: Sendable, Codable {
    static let currentVersion = 2

    var version = SessionIndexCache.currentVersion
    var timeZoneIdentifier: String
    var claude: [String: ClaudeIndexEntry] = [:]
    var codex: [String: IndexedFile<CodexRolloutState>] = [:]
    var codexThreadNames: [String: String] = [:]
    var codexThreadNamesStamp: FileStamp?
}
