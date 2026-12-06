import Foundation

/// A unique scratch directory under the system temporary folder, removed when the value is released.
final class TestDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("cmux-trace-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    /// Writes `lines` joined with newlines, each terminated, and returns the file path.
    @discardableResult
    func write(_ lines: [String], to relativePath: String, terminated: Bool = true) throws -> String {
        let fileURL = url.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = lines.joined(separator: "\n") + (terminated && !lines.isEmpty ? "\n" : "")
        try Data(text.utf8).write(to: fileURL)
        return fileURL.path
    }

    /// Appends raw text to an existing file.
    func append(_ text: String, to path: String) throws {
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }
}
