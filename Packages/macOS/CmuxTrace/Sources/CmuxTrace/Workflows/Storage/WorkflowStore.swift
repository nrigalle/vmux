public import Foundation

/// Saved workflows: one JSON file per workflow in a folder, written atomically.
///
/// Files that do not parse as a workflow are skipped rather than failing the list; ids that could
/// escape the folder are refused.
public actor WorkflowStore {
    private let folder: URL
    private let codec = WorkflowCodec()

    /// Creates a store.
    /// - Parameter folder: Folder holding `<workflow id>.json` files.
    public init(folder: URL) {
        self.folder = folder
    }

    /// Every readable workflow, most recently updated first.
    public func all() -> [Workflow] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap(codec.decode) }
            .sorted { $0.updatedAtMs > $1.updatedAtMs }
    }

    /// The workflow with `id`, nil when missing or unreadable.
    public func workflow(id: String) -> Workflow? {
        guard let url = fileURL(id) else { return nil }
        return (try? Data(contentsOf: url)).flatMap(codec.decode)
    }

    /// Saves `workflow`, replacing any previous version.
    /// - Throws: ``WorkflowStoreError`` for an unsafe id, or file system errors.
    public func save(_ workflow: Workflow) throws {
        guard let url = fileURL(workflow.id) else { throw WorkflowStoreError.unsafeIdentifier(workflow.id) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data((codec.encodedText(workflow) + "\n").utf8).write(to: url, options: .atomic)
    }

    /// Deletes the workflow's file; its runs are kept.
    public func delete(id: String) throws {
        guard let url = fileURL(id) else { throw WorkflowStoreError.unsafeIdentifier(id) }
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func fileURL(_ id: String) -> URL? {
        guard let key = WorkflowStorageKey(id) else { return nil }
        return folder.appendingPathComponent("\(key.rawValue).json")
    }
}
