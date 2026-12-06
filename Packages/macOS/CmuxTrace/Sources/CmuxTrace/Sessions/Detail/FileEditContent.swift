/// What one tool call did to one file, as the texts its transcript records: the edit is counted, and
/// drawn, from them.
enum FileEditContent {
    /// `Edit` and `MultiEdit`: text replaced within the file, in order.
    case replacements([ClaudeToolUse.Replacement])
    /// `Write`: the file's whole new text, and its earlier text when the transcript showed it.
    case write(before: String?, after: String)
    /// `NotebookEdit`: one cell's source, before and after.
    case notebook(oldSource: String, newSource: String)
    /// Codex `apply_patch`: the hunks of one file's change.
    case patch(ApplyPatchParser.FileChange)

    /// Kept lines shown around each change of a whole-file diff.
    private static let fileContext = 3

    /// UTF-8 bytes of the texts.
    var textSize: Int {
        switch self {
        case let .replacements(replacements):
            return replacements.reduce(0) { $0 + $1.old.utf8.count + $1.new.utf8.count }
        case let .write(before, after):
            return (before?.utf8.count ?? 0) + after.utf8.count
        case let .notebook(oldSource, newSource):
            return oldSource.utf8.count + newSource.utf8.count
        case let .patch(change):
            return change.hunks.lazy.flatMap(\.lines).reduce(0) { $0 + $1.text.utf8.count }
        }
    }

    /// Lines the edit adds and removes: a diff of each replaced text, of the file's earlier and new
    /// text, or every written line when the earlier text is unknown.
    func lineCounts(using differ: LineDiffer) -> (added: Int, removed: Int) {
        switch self {
        case let .replacements(replacements):
            var added = 0
            var removed = 0
            for replacement in replacements {
                let change = differ.changes(from: replacement.old, to: replacement.new)
                added += change.added
                removed += change.removed
            }
            return (added, removed)
        case let .write(before?, after):
            return differ.changes(from: before, to: after)
        case let .write(nil, after):
            return (differ.lineCount(of: after), 0)
        case let .notebook(oldSource, newSource):
            return differ.changes(from: oldSource, to: newSource)
        case let .patch(change):
            return (change.added, change.removed)
        }
    }

    /// The edit's hunks. Texts of a Claude call give unnumbered hunks: one per replaced text, the lines
    /// kept within it shown, or those of a whole-file diff with a few kept lines around each change, or
    /// the whole written content. A patch keeps its hunks, numbered when its headers are.
    func hunks(using differ: LineDiffer) -> [SessionDiffHunk] {
        switch self {
        case let .replacements(replacements):
            return replacements.flatMap { fragmentHunks(from: $0.old, to: $0.new, using: differ) }
        case let .write(before?, after):
            let old = differ.lines(of: before)
            let new = differ.lines(of: after)
            return DiffHunkBuilder(context: Self.fileContext).hunks(old: old, new: new, runs: differ.runs(from: old, to: new))
        case let .write(nil, after):
            let lines = differ.lines(of: after).map { SessionDiffLine(kind: .added, text: String($0), oldNumber: nil, newNumber: nil) }
            return [SessionDiffHunk(lines: lines, isWrittenContent: true)]
        case let .notebook(oldSource, newSource):
            return fragmentHunks(from: oldSource, to: newSource, using: differ)
        case let .patch(change):
            return change.hunks.map(diffHunk(of:))
        }
    }

    /// The single hunk of a replaced fragment and its replacement, every line of both shown.
    private func fragmentHunks(from old: String, to new: String, using differ: LineDiffer) -> [SessionDiffHunk] {
        let oldLines = differ.lines(of: old)
        let newLines = differ.lines(of: new)
        return DiffHunkBuilder(context: nil).hunks(old: oldLines, new: newLines, runs: differ.runs(from: oldLines, to: newLines))
    }

    /// A patch hunk as the Files tab draws it, lines numbered on from the header's numbers when it has them.
    private func diffHunk(of hunk: ApplyPatchParser.Hunk) -> SessionDiffHunk {
        var oldNumber = hunk.oldStart
        var newNumber = hunk.newStart
        var lines: [SessionDiffLine] = []
        lines.reserveCapacity(hunk.lines.count)
        for (kind, text) in hunk.lines {
            lines.append(SessionDiffLine(
                kind: kind,
                text: String(text),
                oldNumber: kind == .added ? nil : oldNumber,
                newNumber: kind == .removed ? nil : newNumber
            ))
            if kind != .added { oldNumber = oldNumber.map { $0 + 1 } }
            if kind != .removed { newNumber = newNumber.map { $0 + 1 } }
        }
        return SessionDiffHunk(lines: lines, isWrittenContent: hunk.isWholeText)
    }
}
