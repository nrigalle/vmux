/// Aligns two texts line by line, as a line diff does: the dashboard counts and draws edits from it.
///
/// Texts split at `\n`, and a final newline ends the last line rather than starting an empty one, so
/// `"a\nb\n"` and `"a\nb"` both hold two lines. Lines the texts share at both ends are set aside, and
/// the rest is aligned by Myers' algorithm in its linear-space form: a search from both ends at once
/// finds where an optimal alignment crosses the middle, and each half is aligned the same way. That
/// costs O((N+M)D) time for D differing lines and O(N+M) memory. A part that differs by more than
/// ``maxDistance`` lines is taken as removed then added whole, which keeps the rewrite of a large file
/// cheap and still reads as a valid diff.
struct LineDiffer: Sendable {
    /// A stretch of an alignment: lines both texts hold, or lines only one of them holds.
    enum Run: Sendable, Hashable {
        /// Lines kept, in both texts.
        case same(Int)
        /// Lines only the old text holds.
        case removed(Int)
        /// Lines only the new text holds.
        case added(Int)
    }

    /// Most differing lines aligned exactly within one part of the texts.
    let maxDistance: Int

    /// Creates a differ.
    /// - Parameter maxDistance: Most differing lines aligned exactly; a part beyond it is replaced whole.
    init(maxDistance: Int = 4_096) {
        self.maxDistance = maxDistance
    }

    /// The lines of `text`, split at `\n` bytes; a trailing newline closes the last line.
    func lines(of text: String) -> [Substring] {
        var lines = text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { Substring($0) }
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    /// Lines in `text`.
    func lineCount(of text: String) -> Int {
        lines(of: text).count
    }

    /// Lines `new` adds to `old`, and lines of `old` it removes.
    func changes(from old: String, to new: String) -> (added: Int, removed: Int) {
        var added = 0
        var removed = 0
        for run in runs(from: lines(of: old), to: lines(of: new)) {
            switch run {
            case .same: continue
            case let .removed(count): removed += count
            case let .added(count): added += count
            }
        }
        return (added, removed)
    }

    /// How `old` turns into `new`, in order. Within each change the removed lines come before the added
    /// ones, and neighboring runs of one kind are merged.
    func runs(from old: [Substring], to new: [Substring]) -> [Run] {
        // Equal lines share a number, so the alignment compares integers rather than strings.
        var numbers: [Substring: Int] = [:]
        let before = number(old, with: &numbers)
        let after = number(new, with: &numbers)
        var runs: [Run] = []
        align(before[...], after[...], into: &runs)
        return tidied(runs)
    }

    /// Replaces each line with its number in `numbers`, numbering lines not seen yet.
    private func number(_ lines: [Substring], with numbers: inout [Substring: Int]) -> [Int] {
        lines.map { line in
            if let known = numbers[line] { return known }
            let fresh = numbers.count
            numbers[line] = fresh
            return fresh
        }
    }

    /// Appends the runs aligning `old` with `new`: their shared ends, and the middle split where an
    /// optimal alignment crosses it.
    private func align(_ old: ArraySlice<Int>, _ new: ArraySlice<Int>, into runs: inout [Run]) {
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[old.startIndex + prefix] == new[new.startIndex + prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.endIndex - 1 - suffix] == new[new.endIndex - 1 - suffix] {
            suffix += 1
        }
        let oldMiddle = old[(old.startIndex + prefix)..<(old.endIndex - suffix)]
        let newMiddle = new[(new.startIndex + prefix)..<(new.endIndex - suffix)]

        if prefix > 0 { runs.append(.same(prefix)) }
        if oldMiddle.isEmpty || newMiddle.isEmpty {
            if !oldMiddle.isEmpty { runs.append(.removed(oldMiddle.count)) }
            if !newMiddle.isEmpty { runs.append(.added(newMiddle.count)) }
        } else if let split = middle(of: oldMiddle, newMiddle) {
            align(oldMiddle[..<split.old], newMiddle[..<split.new], into: &runs)
            align(oldMiddle[split.old...], newMiddle[split.new...], into: &runs)
        } else {
            runs.append(.removed(oldMiddle.count))
            runs.append(.added(newMiddle.count))
        }
        if suffix > 0 { runs.append(.same(suffix)) }
    }

    /// A point an optimal alignment of `old` and `new` passes through, from paths grown from both ends
    /// until they overlap (the bisection of Neil Fraser's diff-match-patch). Nil when neither text
    /// shares a line with the other, or when overlapping would take more than ``maxDistance`` edits.
    /// - Returns: Indices into `old` and `new`, strictly inside both unless one of them is empty.
    private func middle(of old: ArraySlice<Int>, _ new: ArraySlice<Int>) -> (old: Int, new: Int)? {
        let oldCount = old.count
        let newCount = new.count
        // Each round extends both paths by one edit, so ceil(D / 2) rounds meet on a path of D edits.
        let rounds = min((oldCount + newCount + 1) / 2, (maxDistance + 1) / 2)
        guard rounds > 0 else { return nil }
        let offset = rounds
        // `forward[offset + k]` is how far along `old` the forward path on diagonal k = x - y reached;
        // `backward` holds the same for the path grown from the ends, x and y counted from the end.
        // Diagonals run from -rounds to rounds, and the first round reads diagonal 1.
        var forward = [Int](repeating: -1, count: 2 * rounds + 2)
        var backward = forward
        forward[offset + 1] = 0
        backward[offset + 1] = 0
        let delta = oldCount - newCount
        // With an odd delta the forward paths reach an overlap first, with an even one the backward paths.
        let forwardMeets = delta % 2 != 0
        // Diagonals that ran off the grid are skipped from then on.
        var forwardStart = 0
        var forwardEnd = 0
        var backwardStart = 0
        var backwardEnd = 0

        for round in 0..<rounds {
            for diagonal in stride(from: -round + forwardStart, through: round - forwardEnd, by: 2) {
                let index = offset + diagonal
                var x = diagonal == -round || (diagonal != round && forward[index - 1] < forward[index + 1])
                    ? forward[index + 1]
                    : forward[index - 1] + 1
                var y = x - diagonal
                while x < oldCount, y < newCount, old[old.startIndex + x] == new[new.startIndex + y] {
                    x += 1
                    y += 1
                }
                forward[index] = x
                if x > oldCount {
                    forwardEnd += 2
                } else if y > newCount {
                    forwardStart += 2
                } else if forwardMeets {
                    let mirror = offset + delta - diagonal
                    if mirror >= 0, mirror < forward.count, backward[mirror] != -1, x >= oldCount - backward[mirror] {
                        return (old.startIndex + x, new.startIndex + y)
                    }
                }
            }
            for diagonal in stride(from: -round + backwardStart, through: round - backwardEnd, by: 2) {
                let index = offset + diagonal
                var x = diagonal == -round || (diagonal != round && backward[index - 1] < backward[index + 1])
                    ? backward[index + 1]
                    : backward[index - 1] + 1
                var y = x - diagonal
                while x < oldCount, y < newCount, old[old.endIndex - 1 - x] == new[new.endIndex - 1 - y] {
                    x += 1
                    y += 1
                }
                backward[index] = x
                if x > oldCount {
                    backwardEnd += 2
                } else if y > newCount {
                    backwardStart += 2
                } else if !forwardMeets {
                    let mirror = offset + delta - diagonal
                    if mirror >= 0, mirror < forward.count, forward[mirror] != -1, forward[mirror] >= oldCount - x {
                        let forwardX = forward[mirror]
                        return (old.startIndex + forwardX, new.startIndex + forwardX - (mirror - offset))
                    }
                }
            }
        }
        return nil
    }

    /// `runs` with the removed and added lines of each change gathered, removed first. Kept runs never
    /// touch: each split falls where a stretch of shared lines ends, so the next part starts with a change.
    private func tidied(_ runs: [Run]) -> [Run] {
        var tidy: [Run] = []
        var removed = 0
        var added = 0
        for run in runs {
            switch run {
            case let .removed(count):
                removed += count
            case let .added(count):
                added += count
            case let .same(count):
                if removed > 0 { tidy.append(.removed(removed)) }
                if added > 0 { tidy.append(.added(added)) }
                removed = 0
                added = 0
                tidy.append(.same(count))
            }
        }
        if removed > 0 { tidy.append(.removed(removed)) }
        if added > 0 { tidy.append(.added(added)) }
        return tidy
    }
}
