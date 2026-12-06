import Foundation

/// Lists the transcript files the index reads.
///
/// Claude Code keeps one `<session-uuid>.jsonl` per session in a folder per project, and each
/// subagent's transcript in `<session-uuid>/subagents/`. Codex keeps `rollout-*.jsonl` files in dated
/// folders under `sessions/`.
struct TranscriptDiscovery: Sendable {
    /// A Claude transcript and the session it bills to.
    struct ClaudeFile: Sendable, Hashable {
        let path: String
        /// Session the usage belongs to: the file's own UUID, or its parent's for a subagent.
        let sessionID: String
        let isSubagent: Bool
    }

    /// Project folders written by Claude Trace's own assistants: never user sessions.
    private static let hiddenProjectMarkers = ["-claude-trace-library-assistant-", "-claude-trace-pipeline-assistant-"]
    /// Codex folders holding archived threads.
    private static let archiveFolderNames: Set<String> = ["archive", "archived", "archives", "archived_sessions"]

    /// Every Claude transcript under the `projects` folder of each home.
    func claudeFiles(homes: [URL]) -> [ClaudeFile] {
        var files: [ClaudeFile] = []
        var seenPaths = Set<String>()
        for home in homes {
            let projects = home.appendingPathComponent("projects", isDirectory: true)
            for project in contents(of: projects) where isDirectory(project) && !isHidden(project) {
                for entry in contents(of: project) {
                    let name = entry.lastPathComponent
                    if name.hasSuffix(".jsonl") {
                        let stem = String(name.dropLast(".jsonl".count))
                        guard isSessionUUID(stem), seenPaths.insert(entry.path).inserted else { continue }
                        files.append(ClaudeFile(path: entry.path, sessionID: stem, isSubagent: false))
                    } else if isSessionUUID(name) {
                        files += subagentFiles(of: entry, sessionID: name, seenPaths: &seenPaths)
                    }
                }
            }
        }
        return files
    }

    /// Every Codex rollout under `sessions/`, archived folders excluded.
    func codexRollouts(home: URL) -> [String] {
        let sessions = home.appendingPathComponent("sessions", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: sessions,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var paths: [String] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if Self.archiveFolderNames.contains(name.lowercased()) {
                enumerator.skipDescendants()
            } else if name.hasPrefix("rollout-"), name.hasSuffix(".jsonl") {
                paths.append(url.path)
            }
        }
        return paths
    }

    /// Codex's thread-name index, `session_index.jsonl` in the Codex home.
    func codexThreadNamesPath(home: URL) -> String {
        home.appendingPathComponent("session_index.jsonl").path
    }

    /// Subagent transcripts of the session whose transcript is at `transcriptPath`: every `.jsonl` in
    /// the `<session-uuid>/subagents` folder beside it, as ``claudeFiles(homes:)`` lists them, sorted.
    func claudeSubagentFiles(ofTranscript transcriptPath: String) -> [String] {
        let sessionFolder = URL(fileURLWithPath: transcriptPath).deletingPathExtension()
        var seenPaths = Set<String>()
        return subagentFiles(of: sessionFolder, sessionID: sessionFolder.lastPathComponent, seenPaths: &seenPaths)
            .map(\.path)
            .sorted()
    }

    private func subagentFiles(of sessionFolder: URL, sessionID: String, seenPaths: inout Set<String>) -> [ClaudeFile] {
        let subagents = sessionFolder.appendingPathComponent("subagents", isDirectory: true)
        return contents(of: subagents).compactMap { transcript in
            guard transcript.pathExtension == "jsonl", seenPaths.insert(transcript.path).inserted else { return nil }
            return ClaudeFile(path: transcript.path, sessionID: sessionID, isSubagent: true)
        }
    }

    private func isHidden(_ project: URL) -> Bool {
        Self.hiddenProjectMarkers.contains { project.lastPathComponent.contains($0) }
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    /// Whether `name` is a lowercase canonical UUID, the only file stem Claude Code uses for sessions.
    private func isSessionUUID(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard bytes.count == 36 else { return false }
        for (index, byte) in bytes.enumerated() {
            if index == 8 || index == 13 || index == 18 || index == 23 {
                guard byte == UInt8(ascii: "-") else { return false }
            } else {
                let isDigit = byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
                let isHexLetter = byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "f")
                guard isDigit || isHexLetter else { return false }
            }
        }
        return true
    }
}
