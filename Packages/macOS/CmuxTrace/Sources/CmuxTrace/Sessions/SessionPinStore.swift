public import Foundation

/// Pinned sessions, stored in Claude Trace's `session-pins.json` so both apps share them.
///
/// The file is a JSON array of ``SessionID/storageKey`` strings; a pin is appended at the end.
public actor SessionPinStore {
    private var file: SharedJSONFile<[String]>

    /// Creates a store.
    /// - Parameter fileURL: The pins file, usually `~/.claude-trace/session-pins.json`.
    public init(fileURL: URL) {
        file = SharedJSONFile(url: fileURL, emptyValue: [])
    }

    /// The pinned sessions, re-read when the file changed.
    public func pinnedSessions() -> Set<SessionID> {
        file.reloadIfChanged()
        return Set(file.value.compactMap(SessionID.init(storageKey:)))
    }

    /// Pins or unpins a session.
    /// - Parameters:
    ///   - pinned: The new state.
    ///   - session: The session.
    /// - Returns: The pinned sessions after the change.
    /// - Throws: File system errors; the stored pins are unchanged on failure.
    @discardableResult
    public func setPinned(_ pinned: Bool, for session: SessionID) throws -> Set<SessionID> {
        file.reloadIfChanged()
        var keys = file.value.filter { $0 != session.storageKey }
        if pinned { keys.append(session.storageKey) }
        if keys != file.value { try file.write(keys) }
        return Set(keys.compactMap(SessionID.init(storageKey:)))
    }
}
