public import Foundation

/// Reads cmux's agent hook stores (`claude-hook-sessions.json`, `codex-hook-sessions.json`) to learn
/// which workspace ran which session.
///
/// cmux's CLI writes these files from agent hooks and prunes records after a week. Only the fields
/// needed here are decoded, and a missing, locked or malformed file reads as empty: placement is a
/// display hint, never a reason to fail. Files are re-read only when their stamp changes.
public actor AgentHookSessionDirectory {
    private struct StoreFile: Decodable {
        let sessions: [String: Record]?
    }

    private struct Record: Decodable {
        let sessionId: String?
        let workspaceId: String?
        let surfaceId: String?
        let transcriptPath: String?
        let cwd: String?
        let startedAt: Double?
        let updatedAt: Double?
    }

    private let stores: [(provider: SessionProvider, url: URL)]
    private var stamps: [SessionProvider: FileStamp] = [:]
    private var placementsByProvider: [SessionProvider: [SessionID: AgentSessionPlacement]] = [:]

    /// Creates a directory.
    /// - Parameter stateDirectory: Folder holding the stores: `$CMUX_AGENT_HOOK_STATE_DIR`, else `~/.cmuxterm`.
    public init(stateDirectory: URL) {
        stores = [
            (.claude, stateDirectory.appendingPathComponent("claude-hook-sessions.json")),
            (.codex, stateDirectory.appendingPathComponent("codex-hook-sessions.json")),
        ]
    }

    /// The folder cmux uses for a given environment.
    public static func stateDirectory(environment: [String: String], homeDirectory: URL) -> URL {
        if let custom = environment["CMUX_AGENT_HOOK_STATE_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return homeDirectory.appendingPathComponent(".cmuxterm", isDirectory: true)
    }

    /// Every known placement, re-reading stores that changed.
    public func placements() -> [SessionID: AgentSessionPlacement] {
        for store in stores {
            let stamp = FileStamp(path: store.url.path)
            guard stamp != stamps[store.provider] else { continue }
            stamps[store.provider] = stamp
            placementsByProvider[store.provider] = stamp == nil ? [:] : read(store.url, provider: store.provider)
        }
        return placementsByProvider.values.reduce(into: [:]) { merged, placements in
            merged.merge(placements) { first, _ in first }
        }
    }

    private func read(_ url: URL, provider: SessionProvider) -> [SessionID: AgentSessionPlacement] {
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(StoreFile.self, from: data)
        else { return [:] }
        var placements: [SessionID: AgentSessionPlacement] = [:]
        for (key, record) in file.sessions ?? [:] {
            let nativeID = record.sessionId ?? key
            guard !nativeID.isEmpty, let workspace = record.workspaceId.flatMap(UUID.init(uuidString:)) else { continue }
            let session = SessionID(provider: provider, nativeID: nativeID)
            placements[session] = AgentSessionPlacement(
                session: session,
                workspaceID: workspace,
                surfaceID: record.surfaceId.flatMap(UUID.init(uuidString:)),
                transcriptPath: record.transcriptPath,
                cwd: record.cwd,
                startedAt: record.startedAt.map(Date.init(timeIntervalSince1970:)),
                updatedAt: record.updatedAt.map(Date.init(timeIntervalSince1970:))
            )
        }
        return placements
    }
}
