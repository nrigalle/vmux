public import Foundation

/// Names given to sessions in the app, stored in Claude Trace's `session-names.json` so both apps share them.
///
/// The file is a JSON object from ``SessionID/storageKey`` to name. A name overrides the session's
/// automatic title; clearing it restores the automatic title.
public actor SessionNameStore {
    private var file: SharedJSONFile<[String: String]>

    /// Creates a store.
    /// - Parameter fileURL: The names file, usually `~/.claude-trace/session-names.json`.
    public init(fileURL: URL) {
        file = SharedJSONFile(url: fileURL, emptyValue: [:])
    }

    /// Custom names by session, re-read when the file changed.
    public func names() -> [SessionID: String] {
        file.reloadIfChanged()
        return Self.parse(file.value)
    }

    /// Sets or clears a session's name.
    /// - Parameters:
    ///   - name: The new name; nil or blank restores the automatic title.
    ///   - session: The session.
    /// - Returns: All names after the change.
    /// - Throws: File system errors; the stored names are unchanged on failure.
    @discardableResult
    public func setName(_ name: String?, for session: SessionID) throws -> [SessionID: String] {
        file.reloadIfChanged()
        var stored = file.value
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        stored[session.storageKey] = trimmed.isEmpty ? nil : trimmed
        if stored != file.value { try file.write(stored) }
        return Self.parse(stored)
    }

    private static func parse(_ stored: [String: String]) -> [SessionID: String] {
        var names: [SessionID: String] = [:]
        for (key, name) in stored where !name.isEmpty {
            if let id = SessionID(storageKey: key) { names[id] = name }
        }
        return names
    }
}
