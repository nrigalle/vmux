import Foundation

/// Reads Codex's `session_index.jsonl`, where `/rename` and automatic naming append
/// `{"id", "thread_name", "updated_at"}` lines; the latest line for an id wins, and a blank name clears it.
struct CodexThreadNames: Sendable {
    /// Longest name kept, in UTF-16 code units.
    private static let maxNameLength = 256

    private struct Entry: Decodable {
        let id: String?
        let threadName: String?

        private enum CodingKeys: String, CodingKey {
            case id
            case threadName = "thread_name"
        }
    }

    /// Thread names by thread id, or an empty map when the file is missing or unreadable.
    func read(path: String, reader: JSONLReader = JSONLReader()) -> [String: String] {
        guard let stamp = FileStamp(path: path) else { return [:] }
        let decoder = JSONDecoder()
        let normalizer = PromptText(maxLength: Self.maxNameLength)
        var names: [String: String] = [:]
        _ = try? reader.forEachLine(path: path, from: 0, to: stamp.size) { line in
            guard let base = line.baseAddress else { return }
            let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
            guard let entry = try? decoder.decode(Entry.self, from: data), let id = entry.id, !id.isEmpty else { return }
            names[id] = entry.threadName.flatMap(normalizer.normalized)
        }
        return names
    }
}
