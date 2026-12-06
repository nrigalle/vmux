import Foundation

/// Reads which files a Codex `apply_patch` call changes, with each change's hunks and the lines it adds
/// and removes.
///
/// A rollout holds patches in two forms. The patch the model sends: `*** Begin Patch`, then per file
/// `*** Add File: <path>` and its `+` lines, `*** Delete File: <path>`, or `*** Update File: <path>`
/// with an optional `*** Move to: <path>` and hunks of ` `, `-` and `+` lines under `@@` lines, then
/// `*** End Patch`. Its `@@` lines name no line numbers, and a deleted file's lines are not part of it.
/// And the changes a code-mode `FileChange` item lists per path: the text of an added or deleted file,
/// or the unified diff of an update, whose `@@ -12,7 +12,8 @@` headers do number the lines.
struct ApplyPatchParser: Sendable {
    /// One file a patch changes; sections of one file are merged into one change.
    struct FileChange: Sendable {
        /// Path as the patch names it; a moved file's new path.
        var path: String
        var added = 0
        var removed = 0
        /// The change's sections: its hunks, or the whole text of a file added or deleted.
        var hunks: [Hunk] = []

        /// Adds a line to the last hunk, starting one when there is none.
        mutating func append(_ kind: SessionDiffLine.Kind, _ text: Substring) {
            if hunks.isEmpty { hunks.append(Hunk()) }
            hunks[hunks.count - 1].lines.append((kind, text))
            switch kind {
            case .added: added += 1
            case .removed: removed += 1
            case .context: break
            }
        }
    }

    /// One section of a change.
    struct Hunk: Sendable {
        /// Number of the first old line, from a unified-diff header; nil when the patch does not number it.
        var oldStart: Int?
        /// Number of the first new line, from a unified-diff header; nil when the patch does not number it.
        var newStart: Int?
        /// Whether the section is the whole text of an added file.
        var isWholeText = false
        /// Lines, without their ` `, `-` or `+` marker.
        var lines: [(kind: SessionDiffLine.Kind, text: Substring)] = []
    }

    /// Which kind of file section a patch line belongs to.
    private enum Section {
        case none, add, update, delete
    }

    private let differ = LineDiffer()

    /// The files a patch changes, in patch order. A section whose header names no path changes no file:
    /// its lines are dropped rather than given to another file.
    func files(inPatch patch: String) -> [FileChange] {
        var files: [FileChange] = []
        var section = Section.none
        for line in differ.lines(of: patch) {
            if let path = value(of: line, after: "*** Add File: ") {
                files.append(FileChange(path: path, hunks: [Hunk(isWholeText: true)]))
                section = .add
            } else if let path = value(of: line, after: "*** Update File: ") {
                files.append(FileChange(path: path))
                section = .update
            } else if let path = value(of: line, after: "*** Delete File: ") {
                files.append(FileChange(path: path))
                section = .delete
            } else if let path = value(of: line, after: "*** Move to: "), section == .update, !path.isEmpty {
                files[files.count - 1].path = path
            } else if section == .add, line.hasPrefix("+") {
                files[files.count - 1].append(.added, line.dropFirst())
            } else if section == .update {
                if line.hasPrefix("@@") {
                    files[files.count - 1].hunks.append(Hunk())
                } else if let (kind, text) = marked(line) {
                    files[files.count - 1].append(kind, text)
                }
            }
        }
        return merged(files.filter { !$0.path.isEmpty })
    }

    /// The files a `FileChange` item lists, in its order.
    func files(inChanges changes: [(path: String, change: CodexItemRecord.FileChange)]) -> [FileChange] {
        changes.compactMap { path, change in
            switch change.type {
            case "add":
                var file = FileChange(path: path, hunks: [Hunk(isWholeText: true)])
                for line in differ.lines(of: change.content ?? "") { file.append(.added, line) }
                return file
            case "delete":
                var file = FileChange(path: path)
                for line in differ.lines(of: change.content ?? "") { file.append(.removed, line) }
                return file
            case "update":
                var file = FileChange(path: change.movePath ?? path)
                for line in differ.lines(of: change.unifiedDiff ?? "") {
                    if line.hasPrefix("@@") {
                        let numbers = startNumbers(inHeader: line)
                        file.hunks.append(Hunk(oldStart: numbers?.old, newStart: numbers?.new))
                    } else if !file.hunks.isEmpty, let (kind, text) = marked(line) {
                        // Lines before the first hunk are the `---` and `+++` file headers.
                        file.append(kind, text)
                    }
                }
                return file
            default:
                return nil
            }
        }
    }

    /// The kind and text of a hunk line; a bare empty line is an empty kept line. Nil for other lines,
    /// such as `\ No newline at end of file` and `*** End of File`.
    private func marked(_ line: Substring) -> (SessionDiffLine.Kind, Substring)? {
        switch line.first {
        case nil: return (.context, line)
        case " ": return (.context, line.dropFirst())
        case "-": return (.removed, line.dropFirst())
        case "+": return (.added, line.dropFirst())
        default: return nil
        }
    }

    /// The first old and new line numbers of a `@@ -12,7 +12,8 @@` header.
    private func startNumbers(inHeader header: Substring) -> (old: Int, new: Int)? {
        var old: Int?
        var new: Int?
        for field in header.split(separator: " ") {
            let number = Int(field.dropFirst().prefix { $0 != "," })
            if field.hasPrefix("-") {
                old = old ?? number
            } else if field.hasPrefix("+") {
                new = new ?? number
            }
        }
        guard let old, let new else { return nil }
        return (old, new)
    }

    /// `files` with the sections of one path joined into one change, in order of first appearance.
    private func merged(_ files: [FileChange]) -> [FileChange] {
        var merged: [FileChange] = []
        for file in files {
            guard let index = merged.firstIndex(where: { $0.path == file.path }) else {
                merged.append(file)
                continue
            }
            merged[index].added += file.added
            merged[index].removed += file.removed
            merged[index].hunks += file.hunks
        }
        return merged
    }

    /// The trimmed text after `marker` when the line starts with it, empty when nothing follows the marker.
    private func value(of line: Substring, after marker: String) -> String? {
        guard line.hasPrefix(marker) else { return nil }
        return line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
    }
}
