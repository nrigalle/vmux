/// Normalizes user-typed text into a one-line session prompt suitable for titles and search.
struct PromptText: Sendable {
    /// Longest prompt kept, in UTF-16 code units.
    let maxLength: Int

    init(maxLength: Int = 300) {
        self.maxLength = maxLength
    }

    /// Prefixes of text an agent CLI injects into the user role: command echoes, hook output,
    /// reminders, interruptions. Such text never names a session.
    private static let injectedPrefixes = [
        "<local-command-", "<system-", "<command-", "<bash-stdout>", "<bash-stderr>",
        "<ide_selection>", "<ide_diagnostics>", "<task-notification>", "<user-prompt-submit-hook>",
        "<environment_context>", "<user_instructions>",
        "Caveat:", "[Request interrupted",
    ]

    /// Whether `raw` was injected by the CLI rather than typed by the user.
    func isInjected(_ raw: String) -> Bool {
        Self.injectedPrefixes.contains { raw.hasPrefix($0) }
    }

    /// ``oneLine(_:)`` of text the user typed, or nil for injected or blank text.
    func normalized(_ raw: String) -> String? {
        guard !isInjected(raw) else { return nil }
        let line = oneLine(raw)
        return line.isEmpty ? nil : line
    }

    /// Collapses whitespace runs to single spaces, trims, and cuts at ``maxLength`` without splitting
    /// a surrogate pair.
    func oneLine(_ raw: String) -> String {
        var result = ""
        var pendingSpace = false
        var length = 0
        for scalar in raw.unicodeScalars {
            if scalar.properties.isWhitespace {
                pendingSpace = !result.isEmpty
                continue
            }
            let needed = scalar.utf16.count + (pendingSpace ? 1 : 0)
            if length + needed > maxLength { break }
            if pendingSpace {
                result.append(" ")
                pendingSpace = false
            }
            result.unicodeScalars.append(scalar)
            length += needed
        }
        return result
    }
}
