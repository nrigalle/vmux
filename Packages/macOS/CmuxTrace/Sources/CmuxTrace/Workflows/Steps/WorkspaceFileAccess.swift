import Foundation

/// Reads and writes files a workflow names, never outside the run's working folder.
///
/// A path must stay inside the folder both as written and once symbolic links are resolved, so neither
/// `../` nor a link planted in the workspace can reach another file. Files are limited to ``maxBytes``.
struct WorkspaceFileAccess: Sendable {
    static let maxBytes = 10 << 20

    /// Reads `path` (relative to `root`, or absolute inside it) as UTF-8.
    func read(_ path: String, root: String) throws -> String {
        let (rootURL, target) = try resolve(path, root: root)
        let resolved = target.resolvingSymlinksInPath()
        guard isInside(resolved, rootURL) else { throw escape(path, throughLink: true) }
        let attributes = try? FileManager.default.attributesOfItem(atPath: resolved.path)
        if let size = attributes?[.size] as? NSNumber, size.intValue > Self.maxBytes {
            throw WorkflowStepError(reason: "File \"\(path)\" is larger than 10 MiB.")
        }
        do {
            return try String(contentsOf: resolved, encoding: .utf8)
        } catch {
            throw WorkflowStepError(reason: "Could not read \"\(path)\": \(error.localizedDescription)")
        }
    }

    /// Writes `content` to `path`, creating missing folders inside `root`.
    func write(_ path: String, content: String, root: String) throws {
        guard content.utf8.count <= Self.maxBytes else {
            throw WorkflowStepError(reason: "Content for \"\(path)\" is larger than 10 MiB.")
        }
        let (rootURL, target) = try resolve(path, root: root)
        var parent = target.deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: parent.path), parent.path != "/" {
            parent = parent.deletingLastPathComponent()
        }
        guard isInside(parent.resolvingSymlinksInPath(), rootURL) else { throw escape(path, throughLink: true) }
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let resolvedParent = target.deletingLastPathComponent().resolvingSymlinksInPath()
            guard isInside(resolvedParent, rootURL) else { throw escape(path, throughLink: true) }
            if FileManager.default.fileExists(atPath: target.path), !isInside(target.resolvingSymlinksInPath(), rootURL) {
                throw escape(path, throughLink: true)
            }
            try Data(content.utf8).write(to: target, options: .atomic)
        } catch let error as WorkflowStepError {
            throw error
        } catch {
            throw WorkflowStepError(reason: "Could not write \"\(path)\": \(error.localizedDescription)")
        }
    }

    /// The resolved root and the lexically normalized target, which must not leave the root.
    private func resolve(_ path: String, root: String) throws -> (URL, URL) {
        let rootURL = URL(fileURLWithPath: root, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        let target = (path.hasPrefix("/")
            ? URL(fileURLWithPath: path)
            : rootURL.appendingPathComponent(path)).standardizedFileURL
        guard isInside(target, rootURL) else { throw escape(path, throughLink: false) }
        return (rootURL, target)
    }

    private func isInside(_ url: URL, _ root: URL) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path == rootPath || path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
    }

    private func escape(_ path: String, throughLink: Bool) -> WorkflowStepError {
        WorkflowStepError(reason: throughLink
            ? "File path \"\(path)\" escapes the run workspace through a symbolic link."
            : "File path \"\(path)\" escapes the run workspace.")
    }
}
