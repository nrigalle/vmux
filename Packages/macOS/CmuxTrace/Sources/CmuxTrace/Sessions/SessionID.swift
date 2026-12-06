/// Identifies a session across providers: the provider plus the id its CLI resumes it by.
public struct SessionID: Sendable, Hashable, Codable, CustomStringConvertible {
    /// The CLI that owns the session.
    public let provider: SessionProvider
    /// Claude session UUID or Codex thread id.
    public let nativeID: String

    /// Creates an id.
    /// - Parameters:
    ///   - provider: The CLI that owns the session.
    ///   - nativeID: The id the CLI resumes the session by.
    public init(provider: SessionProvider, nativeID: String) {
        self.provider = provider
        self.nativeID = nativeID
    }

    /// Key used by Claude Trace's shared pin and name files: the bare UUID for Claude, `codex:<id>` for Codex.
    public var storageKey: String {
        switch provider {
        case .claude: return nativeID
        case .codex: return "codex:\(nativeID)"
        }
    }

    /// Parses a ``storageKey``.
    public init?(storageKey: String) {
        if storageKey.hasPrefix("codex:") {
            let id = String(storageKey.dropFirst("codex:".count))
            guard !id.isEmpty else { return nil }
            self.init(provider: .codex, nativeID: id)
        } else {
            guard !storageKey.isEmpty else { return nil }
            self.init(provider: .claude, nativeID: storageKey)
        }
    }

    public var description: String { storageKey }
}
