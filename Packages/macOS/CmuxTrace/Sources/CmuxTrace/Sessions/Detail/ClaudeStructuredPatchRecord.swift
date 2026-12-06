/// The `toolUseResult.structuredPatch` Claude Code records with an `Edit`, `MultiEdit` or `Write` result:
/// the change the call made to the file, as unified-diff hunks numbered in the file.
///
/// It is the exact change, so it supersedes the diff drawn from the call's own texts. A file a `Write`
/// created has no hunks.
struct ClaudeStructuredPatchRecord: Decodable, Sendable {
    /// One hunk as Claude Code records it.
    struct Hunk: Decodable, Sendable {
        /// Number of the hunk's first line in the file before the edit.
        let oldStart: Int
        /// Number of the hunk's first line in the file after the edit.
        let newStart: Int
        /// Lines, each after its ` `, `-` or `+` marker.
        let lines: [String]
    }

    let hunks: [Hunk]

    private enum CodingKeys: String, CodingKey {
        case toolUseResult
    }

    private enum ResultKeys: String, CodingKey {
        case structuredPatch
    }

    init(from decoder: any Decoder) throws {
        let result = try decoder.container(keyedBy: CodingKeys.self).nestedContainer(keyedBy: ResultKeys.self, forKey: .toolUseResult)
        hunks = (try? result.decode([Hunk].self, forKey: .structuredPatch)) ?? []
    }

    /// Lines the patch adds and removes.
    var lineCounts: (added: Int, removed: Int) {
        var added = 0
        var removed = 0
        for line in hunks.lazy.flatMap(\.lines) {
            if line.hasPrefix("+") { added += 1 } else if line.hasPrefix("-") { removed += 1 }
        }
        return (added, removed)
    }

    /// UTF-8 bytes of the hunks' lines.
    var textSize: Int {
        hunks.lazy.flatMap(\.lines).reduce(0) { $0 + $1.utf8.count }
    }

    /// The hunks, each line numbered from its hunk's start.
    var diffHunks: [SessionDiffHunk] {
        hunks.map { hunk in
            var oldNumber = hunk.oldStart
            var newNumber = hunk.newStart
            var lines: [SessionDiffLine] = []
            for line in hunk.lines {
                let text = String(line.dropFirst())
                switch line.first {
                case " ":
                    lines.append(SessionDiffLine(kind: .context, text: text, oldNumber: oldNumber, newNumber: newNumber))
                    oldNumber += 1
                    newNumber += 1
                case "-":
                    lines.append(SessionDiffLine(kind: .removed, text: text, oldNumber: oldNumber, newNumber: nil))
                    oldNumber += 1
                case "+":
                    lines.append(SessionDiffLine(kind: .added, text: text, oldNumber: nil, newNumber: newNumber))
                    newNumber += 1
                default:
                    // `\ No newline at end of file` marks the line before it and numbers nothing.
                    continue
                }
            }
            return SessionDiffHunk(lines: lines)
        }
    }
}
