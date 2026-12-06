public import Foundation

/// Run states: `<runs folder>/<run id>/state.json`, rewritten atomically on every change.
///
/// A run file left `running` by an app that quit or crashed cannot still be running, so listing
/// rewrites it as interrupted; the person can resume it.
public actor WorkflowRunStore {
    private let folder: URL
    private let codec = WorkflowRunStateCodec()
    private let now: @Sendable () -> Date

    /// Creates a store.
    /// - Parameters:
    ///   - folder: Folder holding one sub-folder per run.
    ///   - now: Clock, injectable for tests.
    public init(folder: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.folder = folder
        self.now = now
    }

    /// Every readable run, newest first. Runs recorded as running, other than `activeRunID`, are
    /// marked interrupted and saved.
    public func all(activeRunID: String?) -> [WorkflowRunState] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var runs: [WorkflowRunState] = []
        for runFolder in folders {
            guard var state = load(runFolder.appendingPathComponent("state.json")) else { continue }
            if state.status == .running, state.runID != activeRunID {
                state.applyInterrupted(at: now().timeIntervalSince1970 * 1_000)
                try? save(state)
            }
            runs.append(state)
        }
        return runs.sorted { $0.startedAtMs > $1.startedAtMs }
    }

    /// The run with `id`, nil when missing or unreadable.
    public func run(id: String) -> WorkflowRunState? {
        guard let url = stateURL(id) else { return nil }
        return load(url)
    }

    /// Saves `state`.
    /// - Throws: ``WorkflowStoreError`` for an unsafe id, or file system errors.
    public func save(_ state: WorkflowRunState) throws {
        guard let url = stateURL(state.runID) else { throw WorkflowStoreError.unsafeIdentifier(state.runID) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((codec.encodedText(state) + "\n").utf8).write(to: url, options: .atomic)
    }

    /// Deletes a run and its folder.
    public func delete(id: String) throws {
        guard let key = WorkflowStorageKey(id) else { throw WorkflowStoreError.unsafeIdentifier(id) }
        let runFolder = folder.appendingPathComponent(key.rawValue, isDirectory: true)
        if FileManager.default.fileExists(atPath: runFolder.path) {
            try FileManager.default.removeItem(at: runFolder)
        }
    }

    private func load(_ url: URL) -> WorkflowRunState? {
        (try? Data(contentsOf: url)).flatMap(codec.decode)
    }

    private func stateURL(_ id: String) -> URL? {
        guard let key = WorkflowStorageKey(id) else { return nil }
        return folder.appendingPathComponent(key.rawValue, isDirectory: true).appendingPathComponent("state.json")
    }
}
