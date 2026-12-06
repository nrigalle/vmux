/// Draws the hunks of an alignment ``LineDiffer`` computed between two texts a transcript recorded.
///
/// The lines get no numbers: the texts are fragments of the file, or its content as the transcript
/// last showed it, so where they sit in the file is not known.
struct DiffHunkBuilder: Sendable {
    /// Kept lines shown around each change, nil to show them all in one hunk.
    let context: Int?

    /// The hunks of `runs`, which align `old` with `new`; none when the texts are equal and context is limited.
    func hunks(old: [Substring], new: [Substring], runs: [LineDiffer.Run]) -> [SessionDiffHunk] {
        var hunks: [SessionDiffHunk] = []
        var lines: [SessionDiffLine] = []
        var hasChange = false
        var oldIndex = 0
        var newIndex = 0
        for (position, run) in runs.enumerated() {
            switch run {
            case let .same(count):
                let kept = old[oldIndex..<(oldIndex + count)]
                oldIndex += count
                newIndex += count
                guard let context else {
                    lines += diffLines(kept, as: .context)
                    continue
                }
                if !hasChange {
                    // Leading lines: only those next to the first change are shown.
                    lines = diffLines(kept.suffix(context), as: .context)
                } else if position == runs.count - 1 || count > 2 * context {
                    // Too long a gap to show whole: close the hunk, and open the next one with the lines
                    // before its change.
                    hunks.append(SessionDiffHunk(lines: lines + diffLines(kept.prefix(context), as: .context)))
                    lines = diffLines(kept.suffix(context), as: .context)
                    hasChange = false
                } else {
                    lines += diffLines(kept, as: .context)
                }
            case let .removed(count):
                lines += diffLines(old[oldIndex..<(oldIndex + count)], as: .removed)
                oldIndex += count
                hasChange = true
            case let .added(count):
                lines += diffLines(new[newIndex..<(newIndex + count)], as: .added)
                newIndex += count
                hasChange = true
            }
        }
        if hasChange || (context == nil && !lines.isEmpty) {
            hunks.append(SessionDiffHunk(lines: lines))
        }
        return hunks
    }

    /// Unnumbered diff lines of one kind.
    private func diffLines(_ texts: ArraySlice<Substring>, as kind: SessionDiffLine.Kind) -> [SessionDiffLine] {
        texts.map { SessionDiffLine(kind: kind, text: String($0), oldNumber: nil, newNumber: nil) }
    }
}
