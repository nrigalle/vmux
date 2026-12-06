import Darwin
import Foundation

// Vmux Claude account switch, part 3 of 5: files under ~/.vmux/claude-accounts.
//
//   <root>/1, <root>/2, ...   login slots (empty folders; Claude keeps each login in its own
//                             Keychain entry, Vmux never sees a token)
//   <root>/settings.json      {"enabled": true, "includeDefaultLogin": true} (amendment D)
//   <root>/state.json         ClaudeAccountState, written atomically under the lock
//   <root>/switch.log         one line per event, never a secret
//   <root>/.lock              flock: the CLI (wrapper pick, move) and the app share the state
//
// `VMUX_CLAUDE_ACCOUNTS_DIR` moves the root, for tests.

/// The switch's one setting file.
public struct ClaudeAccountSettings: Codable, Equatable, Sendable {
    /// Off gives today's behaviour everywhere: no pick, no move, the team pauses on a limit.
    public var enabled: Bool
    /// Whether the login used with no slot variable is a pool member.
    public var includeDefaultLogin: Bool

    /// Creates settings; both default to on.
    public init(enabled: Bool = true, includeDefaultLogin: Bool = true) {
        self.enabled = enabled
        self.includeDefaultLogin = includeDefaultLogin
    }

    /// Reads fields one by one so a partial file keeps the other defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        includeDefaultLogin = try container.decodeIfPresent(Bool.self, forKey: .includeDefaultLogin) ?? true
    }
}

/// Reads and writes the switch's files.
public struct ClaudeAccountStore: Sendable {
    /// The variable that selects a login slot (Claude Code 2.1.322, undocumented).
    public static let slotVariable = "CLAUDE_SECURESTORAGE_CONFIG_DIR"
    /// Set by the wrapper once an account is chosen, so it is never chosen twice; `default`
    /// marks the default login, which has no slot variable to show it.
    public static let chosenVariable = "VMUX_CLAUDE_ACCOUNT"

    public let root: URL

    /// A store at `root`.
    public init(root: URL) {
        self.root = root
    }

    /// The store at `$VMUX_CLAUDE_ACCOUNTS_DIR`, else `~/.vmux/claude-accounts`.
    public static func standard(environment: [String: String] = ProcessInfo.processInfo.environment) -> ClaudeAccountStore {
        if let dir = environment["VMUX_CLAUDE_ACCOUNTS_DIR"], !dir.isEmpty {
            return ClaudeAccountStore(root: URL(fileURLWithPath: (dir as NSString).expandingTildeInPath))
        }
        return ClaudeAccountStore(root: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".vmux/claude-accounts"))
    }

    /// The setting; a missing or unreadable file means on with the default login.
    public func settings() -> ClaudeAccountSettings {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("settings.json")),
              let settings = try? JSONDecoder().decode(ClaudeAccountSettings.self, from: data) else { return ClaudeAccountSettings() }
        return settings
    }

    /// Writes the setting and logs the change.
    public func save(_ settings: ClaudeAccountSettings) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: root.appendingPathComponent("settings.json"), options: .atomic)
        log([ClaudeAccountEvent("setting", [("enabled", String(settings.enabled)), ("includeDefaultLogin", String(settings.includeDefaultLogin))])])
    }

    /// The pool: the default login (when the setting includes it), then every numbered slot
    /// folder in number order. Empty when switching is off or no slot folder exists.
    public func pool() -> [ClaudeAccount] {
        let settings = settings()
        guard settings.enabled else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        let slots = names.compactMap { name -> (Int, ClaudeAccount)? in
            guard let number = Int(name), number > 0 else { return nil }
            var isFolder: ObjCBool = false
            let path = root.appendingPathComponent(name).path
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
            return (number, ClaudeAccount(id: name, directory: path))
        }.sorted { $0.0 < $1.0 }.map(\.1)
        guard !slots.isEmpty else { return [] }
        return (settings.includeDefaultLogin ? [ClaudeAccount.defaultLogin] : []) + slots
    }

    /// Variables that mean a process logs in some other way (API key, Bedrock, Vertex, a
    /// token): such a process is no pool member and is never picked for or moved.
    static let otherLoginVariables = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX"]

    /// The account a process runs on, from its environment: the slot variable's folder,
    /// else the default login. Nil for a slot folder outside the pool, and for a process on
    /// another kind of login (its own `CLAUDE_CONFIG_DIR`, an API key, Bedrock or Vertex).
    public func account(in environment: [String: String], pool: [ClaudeAccount]) -> ClaudeAccount? {
        if Self.isOtherLogin(environment) { return nil }
        guard let dir = environment[Self.slotVariable], !dir.isEmpty else {
            return pool.first { $0.directory == nil }
        }
        let wanted = Self.standardized(dir)
        return pool.first { $0.directory.map(Self.standardized) == wanted }
    }

    /// The environment that says which account the failed Claude process really used (live
    /// run 1, 12 Nov: a mover started outside the hook path had no slot variable, so slot 1's
    /// limit was blamed on the default login). The variables captured at that process's own
    /// launch win (the session's hook record: no slot variable there means the default
    /// login); the mover's environment is used only without a capture, and only when it
    /// names a slot (the mover may run in some other process's environment). Nil when
    /// nothing is known: the account is then unknown and nothing is marked out.
    /// The `VMUX_CLAUDE_ACCOUNT` label is never used to identify an account.
    /// - Parameters:
    ///   - captured: The launch capture of the session's hook record, nil without one.
    ///   - event: The mover's own environment (the hook event's variables on the hook path).
    public static func failedProcessEnvironment(captured: [String: String]?, event: [String: String]) -> [String: String]? {
        if let captured { return captured }
        guard let slot = event[slotVariable], !slot.isEmpty else { return nil }
        return event
    }

    /// Whether an environment logs Claude in some other way than the pool's logins.
    public static func isOtherLogin(_ environment: [String: String]) -> Bool {
        if otherLoginVariables.contains(where: { !(environment[$0] ?? "").isEmpty }) { return true }
        guard let config = environment["CLAUDE_CONFIG_DIR"], !config.isEmpty else { return false }
        return standardized(config) != standardized(NSHomeDirectory() + "/.claude")
    }

    /// POSIX shell text that selects an account for the commands after it.
    public static func shellSelection(of account: ClaudeAccount) -> String {
        if let dir = account.directory {
            return "export \(slotVariable)=\(shellQuote(dir)); export \(chosenVariable)=\(shellQuote(account.id)); "
        }
        return "unset \(slotVariable); export \(chosenVariable)=default; "
    }

    /// Runs `body` on the state under the exclusive file lock and saves what it changed.
    /// The lock is waited for at most `wait` seconds (then `CocoaError.fileLocking`): callers
    /// hold it only for in-memory work, never for a probe, so a busy lock means a stuck holder
    /// and the caller falls back to today's behaviour. An unreadable state file starts from an
    /// empty state (the old file is kept aside). The file is written 0600: it holds resume
    /// commands.
    public func withState<T>(wait: Double = 5, _ body: (inout ClaudeAccountState) throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let lockPath = root.appendingPathComponent(".lock").path
        let descriptor = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(descriptor) }
        let deadline = Date().addingTimeInterval(wait)
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR, Date() < deadline else { throw CocoaError(.fileLocking) }
            usleep(20_000)
        }
        defer { flock(descriptor, LOCK_UN) }
        let url = root.appendingPathComponent("state.json")
        var state = ClaudeAccountState()
        if let data = try? Data(contentsOf: url) {
            if let saved = try? JSONDecoder().decode(ClaudeAccountState.self, from: data) {
                state = saved
            } else {
                try? FileManager.default.moveItem(at: url, to: root.appendingPathComponent("state.unreadable-\(Int(Date().timeIntervalSince1970)).json"))
                log([ClaudeAccountEvent("state-reset", [("reason", "unreadable state.json kept aside")])])
            }
        }
        let before = state
        let result = try body(&state)
        if state != before {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try Self.writePrivately(encoder.encode(state), to: url)
        }
        return result
    }

    /// Writes a file atomically with mode 0600 from its first byte (temp file, then rename).
    static func writePrivately(_ data: Data, to url: URL) throws {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(getpid()).tmp")
        let descriptor = open(temp.path, O_CREAT | O_WRONLY | O_TRUNC, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let written = data.withUnsafeBytes { write(descriptor, $0.baseAddress, data.count) }
        fchmod(descriptor, 0o600)
        close(descriptor)
        guard written == data.count, rename(temp.path, url.path) == 0 else {
            unlink(temp.path)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// Reads the state without the lock, for display.
    public func peekState() -> ClaudeAccountState {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("state.json")),
              let state = try? JSONDecoder().decode(ClaudeAccountState.self, from: data) else { return ClaudeAccountState() }
        return state
    }

    /// Appends one line per event to `switch.log`: UTC time, event, then `key=value` fields.
    /// Values are single-line; nothing here ever holds a token.
    public func log(_ events: [ClaudeAccountEvent], now: Date = Date()) {
        guard !events.isEmpty else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: now)
        let text = events.map { event in
            ([stamp, event.kind] + event.fields.map { "\($0.0)=\(Self.oneLine($0.1))" }).joined(separator: " ") + "\n"
        }.joined()
        let path = root.appendingPathComponent("switch.log").path
        let descriptor = open(path, O_CREAT | O_WRONLY | O_APPEND, 0o600)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        _ = text.withCString { write(descriptor, $0, strlen($0)) }
    }

    /// Single-quotes a value for a POSIX shell.
    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func standardized(_ path: String) -> String {
        ((path as NSString).expandingTildeInPath as NSString).standardizingPath
    }

    private static func oneLine(_ value: String) -> String {
        let flat = value.split(whereSeparator: \.isNewline).joined(separator: " ")
        return flat.contains(" ") ? "\"\(flat)\"" : flat
    }
}
