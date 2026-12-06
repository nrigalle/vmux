import Foundation

/// What a transcript last showed of each file it wrote or read in full, so that a later `Write` of the
/// same file can count the lines it removes.
///
/// Edits are replayed on the known text to keep it current; one whose text is missing makes the file
/// unknown again. Bounded: a text over ``maxFileBytes`` is not kept, and the least recently used files
/// are forgotten once the kept texts would exceed ``maxTotalBytes``.
struct KnownFileContents {
    private struct Entry {
        let content: String
        var lastUse: Int
    }

    /// Largest text kept for one file, in UTF-8 bytes.
    let maxFileBytes: Int
    /// Most bytes kept across files.
    let maxTotalBytes: Int
    private var entries: [String: Entry] = [:]
    private var totalBytes = 0
    /// Advances on every store or lookup, ordering entries by recency.
    private var clock = 0

    /// Creates an empty store.
    /// - Parameters:
    ///   - maxFileBytes: Largest text kept for one file.
    ///   - maxTotalBytes: Most bytes kept across files.
    init(maxFileBytes: Int = 1 << 20, maxTotalBytes: Int = 8 << 20) {
        self.maxFileBytes = maxFileBytes
        self.maxTotalBytes = maxTotalBytes
    }

    /// The file's known text, nil when the transcript never showed all of it or it was forgotten.
    mutating func content(of path: String) -> String? {
        guard var entry = entries[path] else { return nil }
        clock += 1
        entry.lastUse = clock
        entries[path] = entry
        return entry.content
    }

    /// Records `content` as the file's text, or forgets the file when the text is too large to keep.
    mutating func set(_ content: String, for path: String) {
        forget(path)
        let bytes = content.utf8.count
        guard bytes <= maxFileBytes else { return }
        while totalBytes + bytes > maxTotalBytes, let stalest = entries.min(by: { $0.value.lastUse < $1.value.lastUse })?.key {
            forget(stalest)
        }
        clock += 1
        entries[path] = Entry(content: content, lastUse: clock)
        totalBytes += bytes
    }

    /// Replays one text replacement of an edit on the file's known text.
    /// - Parameters:
    ///   - old: Text replaced, matched exactly.
    ///   - new: Replacement text.
    ///   - everywhere: Whether every occurrence is replaced rather than the first.
    ///   - path: The edited file.
    mutating func replace(_ old: String, with new: String, everywhere: Bool, in path: String) {
        guard let content = content(of: path) else { return }
        guard !old.isEmpty, let first = content.range(of: old, options: .literal) else {
            forget(path)
            return
        }
        let edited = everywhere
            ? content.replacingOccurrences(of: old, with: new, options: .literal)
            : content.replacingCharacters(in: first, with: new)
        set(edited, for: path)
    }

    /// Makes the file unknown.
    mutating func forget(_ path: String) {
        guard let entry = entries.removeValue(forKey: path) else { return }
        totalBytes -= entry.content.utf8.count
    }
}
