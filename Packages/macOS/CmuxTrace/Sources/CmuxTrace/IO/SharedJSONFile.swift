import Foundation

/// A small JSON document another app may also write, re-read only when its stamp changes.
///
/// Claude Trace (the editor extension) keeps pins and names in the same files; reading on stamp
/// changes keeps both apps in agreement, and atomic writes mean neither ever sees a torn file.
/// A missing or corrupt file reads as `emptyValue`.
struct SharedJSONFile<Value: Codable & Sendable>: Sendable {
    let url: URL
    let emptyValue: Value
    private(set) var value: Value
    private var stamp: FileStamp?

    init(url: URL, emptyValue: Value) {
        self.url = url
        self.emptyValue = emptyValue
        value = emptyValue
    }

    /// Re-reads the file if it changed since the last read or write.
    mutating func reloadIfChanged() {
        let current = FileStamp(path: url.path)
        guard current != stamp else { return }
        stamp = current
        guard current != nil, let data = try? Data(contentsOf: url) else {
            value = emptyValue
            return
        }
        value = (try? JSONDecoder().decode(Value.self, from: data)) ?? emptyValue
    }

    /// Replaces the document on disk atomically and remembers the written stamp.
    /// - Throws: Encoding or file system errors; the in-memory value is unchanged on failure.
    mutating func write(_ newValue: Value) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(newValue)
        data.append(0x0A)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        value = newValue
        stamp = FileStamp(path: url.path)
    }
}
