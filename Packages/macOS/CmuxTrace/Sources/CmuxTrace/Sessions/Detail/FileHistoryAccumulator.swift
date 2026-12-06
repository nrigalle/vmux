import Foundation

/// The recorded edits of one file, collected while the builders read a session, for its Files tab.
///
/// A Claude edit waits for its result: the structured patch a result records is the exact change and
/// supersedes the diff of the call's own texts. Edits are drawn once settled. Bounded: the newest
/// ``SessionDetailReader/maxFileEdits`` edits and ``SessionDetailReader/maxFileDiffLines`` lines are
/// kept, oldest first to go, and an edit drawn from more than ``SessionDetailReader/maxEditTextBytes``
/// of text, or with more lines than a whole history holds, keeps a single too-large hunk.
struct FileHistoryAccumulator {
    private struct Entry {
        /// Order in which the builders met the edit: breaks ties between equal dates, and names the edit.
        let handle: Int
        let date: Date?
        let tool: String
        let provenance: String?
        var failed = false
        var added: Int
        var removed: Int
        /// The call's texts, until the edit is drawn.
        var content: FileEditContent?
        var hunks: [SessionDiffHunk] = []
        var lineCount = 0

        /// Whether this edit comes before `other` in the history: by time, an edit whose time is unknown
        /// first, then in the order met.
        func precedes(_ other: Entry) -> Bool {
            (date ?? .distantPast, handle) < (other.date ?? .distantPast, other.handle)
        }
    }

    /// The placeholder hunk of an edit too large to show with the others.
    private static let tooLarge = SessionDiffHunk(lines: [], isTooLarge: true)

    /// The file followed.
    let path: String
    /// Edits kept, in the order met.
    private var entries: [Entry] = []
    private var dropped = 0
    private var lineCount = 0
    private var lastHandle = 0
    private let differ = LineDiffer()

    /// Creates an empty history of the file at `path`.
    init(path: String) {
        self.path = path
    }

    /// Adds an edit of the file.
    /// - Parameters:
    ///   - content: The call's texts.
    ///   - added: Lines counted as added from them.
    ///   - removed: Lines counted as removed from them.
    ///   - date: When the call was made.
    ///   - tool: The tool called.
    ///   - provenance: The agent the transcript attributes the call to.
    ///   - awaitsResult: Whether a later result may record the exact change; otherwise the edit is drawn now.
    /// - Returns: The edit's handle, for its result and failure.
    mutating func append(
        _ content: FileEditContent,
        added: Int,
        removed: Int,
        date: Date?,
        tool: String,
        provenance: String?,
        awaitsResult: Bool
    ) -> Int {
        lastHandle += 1
        entries.append(Entry(handle: lastHandle, date: date, tool: tool, provenance: provenance, added: added, removed: removed, content: content))
        if entries.count > SessionDetailReader.maxFileEdits { dropOldest() }
        if !awaitsResult { settle(lastHandle, with: nil) }
        return lastHandle
    }

    /// Marks an edit a failed attempt; does nothing when it was already dropped.
    mutating func markFailed(_ handle: Int) {
        guard let index = entries.firstIndex(where: { $0.handle == handle }) else { return }
        entries[index].failed = true
    }

    /// Draws an edit, from `patch` when it holds hunks, else from the call's texts; does nothing when
    /// the edit is already drawn or dropped.
    mutating func settle(_ handle: Int, with patch: ClaudeStructuredPatchRecord?) {
        guard let index = entries.firstIndex(where: { $0.handle == handle }), let content = entries[index].content else { return }
        var entry = entries[index]
        entry.content = nil
        if let patch, !patch.hunks.isEmpty {
            (entry.added, entry.removed) = patch.lineCounts
            entry.hunks = patch.textSize > SessionDetailReader.maxEditTextBytes ? [Self.tooLarge] : patch.diffHunks
        } else {
            entry.hunks = content.textSize > SessionDetailReader.maxEditTextBytes ? [Self.tooLarge] : content.hunks(using: differ)
        }
        entry.lineCount = entry.hunks.reduce(0) { $0 + $1.lines.count }
        if entry.lineCount > SessionDetailReader.maxFileDiffLines {
            entry.hunks = [Self.tooLarge]
            entry.lineCount = 0
        }
        entries[index] = entry
        lineCount += entry.lineCount
        while lineCount > SessionDetailReader.maxFileDiffLines { dropOldest() }
    }

    /// Draws every edit still waiting for a result, from the call's texts: the transcript ended first.
    mutating func settleAll() {
        for handle in entries.filter({ $0.content != nil }).map(\.handle) {
            settle(handle, with: nil)
        }
    }

    /// The history: kept edits oldest first, numbered after the dropped ones.
    func history() -> SessionFileHistory {
        let ordered = entries.sorted { $0.precedes($1) }
        let edits = ordered.enumerated().map { offset, entry in
            SessionFileEdit(
                number: dropped + offset + 1,
                date: entry.date,
                tool: entry.tool,
                provenance: entry.provenance,
                failed: entry.failed,
                linesAdded: entry.added,
                linesRemoved: entry.removed,
                hunks: entry.hunks
            )
        }
        return SessionFileHistory(path: path, edits: edits, droppedEdits: dropped)
    }

    /// Drops the earliest edit. Every dropped edit precedes every kept one, so numbers stay the same
    /// whichever transcript, the session's or a subagent's, is read first.
    private mutating func dropOldest() {
        guard let oldest = entries.indices.min(by: { entries[$0].precedes(entries[$1]) }) else { return }
        lineCount -= entries[oldest].lineCount
        entries.remove(at: oldest)
        dropped += 1
    }
}
