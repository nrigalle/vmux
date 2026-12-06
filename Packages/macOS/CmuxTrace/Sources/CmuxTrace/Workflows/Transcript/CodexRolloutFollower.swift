public import Foundation

/// Follows a Codex session's rollout while its agent writes it: a turn ends with a `task_complete`
/// event, which also carries the agent's final message.
///
/// The rollout is the one Codex reported when it created the session, else it is looked up by the
/// session id when it appears (see ``rollout(of:in:around:searchesEverywhere:)``). Each call then
/// reads only the complete lines added since the previous one.
public actor CodexRolloutFollower: WorkflowTurnSource {
    /// Shortest time between two searches of the whole sessions folder, in seconds.
    static let searchInterval: TimeInterval = 5

    private let sessionID: String
    private let sessionsFolder: URL
    private let skipsExistingLines: Bool
    private let reader = JSONLReader()
    private let timestamps = JavaScriptDateParser()
    private var path: String?
    private var lastFullSearch: TimeInterval?
    private var offset: UInt64 = 0
    private var reply = ""

    /// Creates a follower.
    /// - Parameters:
    ///   - sessionID: The Codex session (thread) id.
    ///   - sessionsFolder: `~/.codex/sessions`, or the `sessions` folder of `$CODEX_HOME`.
    ///   - rolloutPath: The rollout, when already known.
    ///   - skipsExistingLines: Start at the rollout's end as it is when first found, for a resumed session.
    public init(sessionID: String, sessionsFolder: URL, rolloutPath: String? = nil, skipsExistingLines: Bool = false) {
        self.sessionID = sessionID
        self.sessionsFolder = sessionsFolder
        self.skipsExistingLines = skipsExistingLines
        if let rolloutPath, let size = FileStamp(path: rolloutPath)?.size {
            path = rolloutPath
            offset = skipsExistingLines ? size : 0
        }
    }

    public func turnEnded(since sinceMs: Double) -> Bool {
        guard let path = locateRollout(), let size = FileStamp(path: path)?.size, size > offset else { return false }
        var ended = false
        guard let outcome = try? reader.forEachLine(path: path, from: offset, to: size, { line in
            guard let completion = self.completion(in: line) else { return }
            if !completion.message.isEmpty { reply = completion.message }
            if completion.endedAtMs >= sinceMs { ended = true }
        }) else { return false }
        offset = outcome.resumeOffset
        return ended
    }

    public var lastAssistantText: String {
        reply
    }

    public func transcriptSize() -> UInt64? {
        locateRollout().flatMap { FileStamp(path: $0)?.size }
    }

    /// The rollout's path, searched for when not found yet; nil while Codex has not written it.
    /// A resumed session's follower is located before its terminal opens, so its first line read
    /// is the first the resumed session writes.
    public func locateRollout() -> String? {
        if let path { return path }
        let now = ProcessInfo.processInfo.systemUptime
        let searchesEverywhere = lastFullSearch.map { now - $0 >= Self.searchInterval } ?? true
        if searchesEverywhere { lastFullSearch = now }
        guard let found = Self.rollout(of: sessionID, in: sessionsFolder, searchesEverywhere: searchesEverywhere) else { return nil }
        path = found
        offset = skipsExistingLines ? FileStamp(path: found)?.size ?? 0 : 0
        return found
    }

    /// The newest rollout of `sessionID`, `rollout-<time>-<id>.jsonl` in a `YYYY/MM/DD` folder.
    ///
    /// Codex files a session under the local date it started (UTC when the local zone is unknown), so
    /// the folders of `date` and the day before, in both zones, are listed first; the whole folder is
    /// walked only when they hold no match and `searchesEverywhere` allows it.
    static func rollout(of sessionID: String, in folder: URL, around date: Date = Date(), searchesEverywhere: Bool = true) -> String? {
        let suffix = "-\(sessionID).jsonl"
        for day in recentDayFolders(around: date) {
            let dayFolder = folder.appendingPathComponent(day, isDirectory: true)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dayFolder.path)) ?? []
            if let newest = names.filter({ $0.hasPrefix("rollout-") && $0.hasSuffix(suffix) }).max() {
                return dayFolder.appendingPathComponent(newest).path
            }
        }
        guard searchesEverywhere, let files = FileManager.default.enumerator(atPath: folder.path) else { return nil }
        var newest: (name: String, relativePath: String)?
        for case let relativePath as String in files where relativePath.hasSuffix(suffix) {
            let name = (relativePath as NSString).lastPathComponent
            if name.hasPrefix("rollout-"), name > newest?.name ?? "" { newest = (name, relativePath) }
        }
        return newest.map { folder.appendingPathComponent($0.relativePath).path }
    }

    /// `YYYY/MM/DD` of `date` and the day before, local then UTC, without repeats.
    static func recentDayFolders(around date: Date) -> [String] {
        var folders: [String] = []
        for zone in [TimeZone.current, TimeZone(identifier: "UTC") ?? .current] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            for dayOffset in [0, -1] {
                guard let day = calendar.date(byAdding: .day, value: dayOffset, to: date) else { continue }
                let parts = calendar.dateComponents([.year, .month, .day], from: day)
                let folder = String(format: "%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
                if !folders.contains(folder) { folders.append(folder) }
            }
        }
        return folders
    }

    /// The end time and final message of a `task_complete` event line, nil for any other line. The
    /// line's own millisecond timestamp is the end time; without one, the last millisecond of the
    /// event's `completed_at` second, so a turn ending within the second it was awaited still counts.
    private func completion(in line: UnsafeRawBufferPointer) -> (endedAtMs: Double, message: String)? {
        guard let record = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              record["type"] as? String == "event_msg",
              let payload = record["payload"] as? [String: Any],
              payload["type"] as? String == "task_complete" else { return nil }
        let message = payload["last_agent_message"] as? String ?? ""
        if let stamp = record["timestamp"] as? String {
            let milliseconds = timestamps.milliseconds(from: stamp)
            if !milliseconds.isNaN { return (milliseconds, message) }
        }
        let seconds = (payload["completed_at"] as? Double) ?? (payload["completed_at"] as? String).flatMap(Double.init) ?? 0
        return (seconds * 1_000 + 999, message)
    }
}
