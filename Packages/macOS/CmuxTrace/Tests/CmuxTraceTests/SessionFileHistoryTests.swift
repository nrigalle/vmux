import Foundation
import Testing
@testable import CmuxTrace

@Suite("Session file history")
struct SessionFileHistoryTests {
    private let fixtures = TranscriptFixtures()
    private let reader = SessionDetailReader(claudeRateCard: .published, openAIRateCard: .published)
    private let sessionID = "3a62c323-f105-4ba1-998d-89718e7ef034"
    private let noon = "2030-01-01T12:00:00.000Z"
    private let file = "/repo/Sources/App.swift"

    private func summary(_ provider: SessionProvider, path: String) -> SessionSummary {
        SessionSummary(
            id: SessionID(provider: provider, nativeID: sessionID),
            automaticTitle: nil,
            firstPrompt: nil,
            cwd: nil,
            gitBranch: nil,
            model: nil,
            startedAt: nil,
            lastActivityAt: Date(timeIntervalSince1970: 1_900_000_000),
            usage: PricedUsage(),
            contextTokens: nil,
            toolCalls: nil,
            transcriptPath: path,
            hasSkippedLines: false
        )
    }

    /// The history of `path` in a Claude session, and the session's detail for the same transcripts.
    private func claudeHistory(
        _ lines: [String],
        subagents: [[String]] = [],
        of path: String? = nil
    ) async throws -> (history: SessionFileHistory, detail: SessionDetail) {
        let directory = try TestDirectory()
        let project = "claude/projects/-repo"
        for (number, subagent) in subagents.enumerated() {
            try directory.write(subagent, to: "\(project)/\(sessionID)/subagents/agent-\(number).jsonl")
        }
        let transcript = try directory.write(lines, to: "\(project)/\(sessionID).jsonl")
        let session = summary(.claude, path: transcript)
        return (try await reader.edits(ofFile: path ?? file, in: session), try await reader.read(session))
    }

    /// The history of the followed file in a Codex session, and the session's detail.
    private func codexHistory(_ lines: [String]) async throws -> (history: SessionFileHistory, detail: SessionDetail) {
        let directory = try TestDirectory()
        let rollout = try directory.write(lines, to: "rollout-2030-01-01T11-00-00-thread-1.jsonl")
        let session = summary(.codex, path: rollout)
        return (try await reader.edits(ofFile: file, in: session), try await reader.read(session))
    }

    private func edit(_ id: String, _ old: String, _ new: String, path: String? = nil, at timestamp: String? = nil, agent: String? = nil) -> String {
        let input = fixtures.object(["file_path": path ?? file, "old_string": old, "new_string": new])
        return fixtures.claudeToolUse("Edit", id: id, input: input, at: timestamp ?? noon, agent: agent)
    }

    private func line(_ kind: SessionDiffLine.Kind, _ text: String, _ old: Int? = nil, _ new: Int? = nil) -> SessionDiffLine {
        SessionDiffLine(kind: kind, text: text, oldNumber: old, newNumber: new)
    }

    private func date(_ text: String) -> Date {
        TimestampParser().date(from: text)!
    }

    // MARK: Claude

    @Test func aResultsStructuredPatchIsTheEditsNumberedHunks() async throws {
        let input = fixtures.object(["file_path": file, "old_string": "old()", "new_string": "new()", "replace_all": true])
        let result = fixtures.claudeEditResult(for: "e1", path: file, hunks: [
            (oldStart: 5, newStart: 5, lines: [" a", "-old()", "+new()", " b"]),
            // `\ No newline at end of file` notes the line before it: it is no line of the file.
            (oldStart: 20, newStart: 20, lines: [" c", "-old()", "\\ No newline at end of file", "+new()", "\\ No newline at end of file"]),
        ], at: noon)
        // The result is recorded twice, as a resumed transcript can: it settles the edit once.
        let (history, detail) = try await claudeHistory([
            fixtures.claudeToolUse("Edit", id: "e1", input: input, at: noon),
            result,
            result,
        ])

        // Replacing every occurrence changed two places: the texts alone could only tell one.
        #expect(history.edits.count == 1)
        let edit = try #require(history.edits.first)
        #expect(edit.number == 1)
        #expect(edit.tool == "Edit")
        #expect(edit.date == date(noon))
        #expect(edit.provenance == nil)
        #expect(!edit.failed)
        #expect(edit.linesAdded == 2)
        #expect(edit.linesRemoved == 2)
        #expect(edit.hunks == [
            SessionDiffHunk(lines: [line(.context, "a", 5, 5), line(.removed, "old()", 6), line(.added, "new()", nil, 6), line(.context, "b", 7, 7)]),
            SessionDiffHunk(lines: [line(.context, "c", 20, 20), line(.removed, "old()", 21), line(.added, "new()", nil, 21)]),
        ])
        // The Files list counts the same exact change.
        #expect(detail.filesTouched == [SessionFileEdits(path: file, edits: 1, linesAdded: 2, linesRemoved: 2)])
    }

    @Test func withoutAPatchAnEditIsDiffedFromItsTextsUnnumbered() async throws {
        let (history, detail) = try await claudeHistory([
            edit("e1", "a\nb\nc", "a\nB\nc"),
            fixtures.claudeResult(for: "e1", at: noon),
        ])

        let edit = try #require(history.edits.first)
        #expect(edit.hunks == [
            SessionDiffHunk(lines: [line(.context, "a"), line(.removed, "b"), line(.added, "B"), line(.context, "c")]),
        ])
        #expect(edit.linesAdded == 1)
        #expect(edit.linesRemoved == 1)
        #expect(detail.filesTouched == [SessionFileEdits(path: file, edits: 1, linesAdded: 1, linesRemoved: 1)])
    }

    @Test func aPatchOnALineAnsweringTwoCallsIsLeftUnused() async throws {
        let shared = fixtures.claudeEditResult(for: "e1", path: file, hunks: [(oldStart: 9, newStart: 9, lines: ["-a", "+b"])], at: noon)
            .replacingOccurrences(of: #""content":[{"#, with: #""content":[{"content":"done","tool_use_id":"e2","type":"tool_result"},{"#)
        let (history, _) = try await claudeHistory([edit("e1", "a", "b"), edit("e2", "c", "d"), shared])

        #expect(shared.contains(#""tool_use_id":"e2""#))
        #expect(history.edits.map(\.hunks) == [
            [SessionDiffHunk(lines: [line(.removed, "a"), line(.added, "b")])],
            [SessionDiffHunk(lines: [line(.removed, "c"), line(.added, "d")])],
        ])
    }

    @Test func aMultiEditWithoutPatchDrawsOneHunkPerReplacement() async throws {
        let input = fixtures.object([
            "file_path": file,
            "edits": [["old_string": "x", "new_string": "y"], ["old_string": "p\nq", "new_string": "p"]] as [Any],
        ])
        let (history, _) = try await claudeHistory([fixtures.claudeToolUse("MultiEdit", id: "m1", input: input, at: noon)])

        let edit = try #require(history.edits.first)
        #expect(edit.tool == "MultiEdit")
        #expect(edit.hunks == [
            SessionDiffHunk(lines: [line(.removed, "x"), line(.added, "y")]),
            SessionDiffHunk(lines: [line(.context, "p"), line(.removed, "q")]),
        ])
        #expect(edit.linesAdded == 1)
        #expect(edit.linesRemoved == 2)
    }

    @Test func aWriteShowsItsContentOrADiffAgainstTheTextLastShown() async throws {
        let original = (1...26).map { "L\($0)" }
        var rewritten = original
        for number in [5, 12, 21] { rewritten[number - 1] = "X\(number)" }
        let (history, detail) = try await claudeHistory([
            fixtures.claudeToolUse("Write", id: "w1", input: fixtures.object(["file_path": file, "content": "one\ntwo\n"]), at: noon),
            // A created file: Claude Code records no hunk for it.
            fixtures.claudeEditResult(for: "w1", path: file, hunks: [], at: noon),
            fixtures.claudeToolUse("Read", id: "r1", input: fixtures.object(["file_path": file]), at: noon),
            fixtures.claudeReadResult(for: "r1", path: file, content: original.joined(separator: "\n") + "\n", at: noon),
            fixtures.claudeToolUse("Write", id: "w2", input: fixtures.object(["file_path": file, "content": rewritten.joined(separator: "\n")]), at: noon),
            fixtures.claudeResult(for: "w2", at: noon),
        ])

        #expect(history.edits.map(\.tool) == ["Write", "Write"])
        #expect(history.edits.first?.hunks == [SessionDiffHunk(lines: [line(.added, "one"), line(.added, "two")], isWrittenContent: true)])
        // Three kept lines lead into the first change and trail the last; the six lines between the
        // first two changes stay in their hunk, while the eight before the third open a new one.
        let kept = { (numbers: ClosedRange<Int>) in numbers.map { self.line(.context, "L\($0)") } }
        #expect(history.edits.last?.hunks == [
            SessionDiffHunk(lines: kept(2...4) + [line(.removed, "L5"), line(.added, "X5")] + kept(6...11)
                + [line(.removed, "L12"), line(.added, "X12")] + kept(13...15)),
            SessionDiffHunk(lines: kept(18...20) + [line(.removed, "L21"), line(.added, "X21")] + kept(22...24)),
        ])
        #expect(history.edits.map(\.linesAdded) == [2, 3])
        #expect(history.edits.map(\.linesRemoved) == [0, 3])
        #expect(detail.filesTouched == [SessionFileEdits(path: file, edits: 2, linesAdded: 5, linesRemoved: 3)])
    }

    @Test func aFailedEditIsKeptAsAFailedAttempt() async throws {
        let (history, _) = try await claudeHistory([
            edit("e1", "a", "b"),
            fixtures.claudeResult(for: "e1", at: noon, isError: true),
            edit("e2", "a", "c"),
            fixtures.claudeEditResult(for: "e2", path: file, hunks: [(oldStart: 3, newStart: 3, lines: ["-a", "+c"])], at: noon),
            // Claude Code refuses an edit that changes nothing: the attempt shows the text it named, if any.
            edit("e3", "same", "same"),
            fixtures.claudeResult(for: "e3", at: noon, isError: true),
            edit("e4", "", ""),
            fixtures.claudeResult(for: "e4", at: noon, isError: true),
        ])

        #expect(history.edits.map(\.failed) == [true, false, true, true])
        #expect(history.edits.map(\.hunks) == [
            [SessionDiffHunk(lines: [line(.removed, "a"), line(.added, "b")])],
            [SessionDiffHunk(lines: [line(.removed, "a", 3), line(.added, "c", nil, 3)])],
            [SessionDiffHunk(lines: [line(.context, "same")])],
            [],
        ])
    }

    @Test func subagentEditsComeInTimeOrderWithTheirAgent() async throws {
        let (history, _) = try await claudeHistory(
            [edit("e1", "a", "b", at: "2030-01-01T10:05:00.000Z"), edit("e2", "c", "d", at: "not a time")],
            subagents: [[edit("s1", "x", "y", at: "2030-01-01T10:02:00.000Z", agent: "Explore")]]
        )

        // An edit whose time cannot be read counts as the earliest.
        #expect(history.edits.map(\.number) == [1, 2, 3])
        #expect(history.edits.map(\.date) == [nil, date("2030-01-01T10:02:00.000Z"), date("2030-01-01T10:05:00.000Z")])
        #expect(history.edits.map(\.provenance) == [nil, "Explore", nil])
    }

    @Test func anotherFilesEditsAreNeverIncluded() async throws {
        let other = "/repo/Sources/Other.swift"
        let (history, _) = try await claudeHistory([
            edit("e1", "a", "b"),
            edit("e2", "c", "d", path: other),
            fixtures.claudeToolUse("Write", id: "w1", input: fixtures.object(["file_path": other, "content": "e\n"]), at: noon),
            edit("e3", "f", "g"),
        ])

        #expect(history.path == file)
        #expect(history.edits.map(\.number) == [1, 2])
        #expect(history.edits.flatMap(\.hunks).flatMap(\.lines).map(\.text) == ["a", "b", "f", "g"])
        let unknown = try await claudeHistory([edit("e1", "a", "b")], of: "/repo/Sources/None.swift").history
        #expect(unknown.edits.isEmpty)
        #expect(unknown.droppedEdits == 0)
        // Asked for a file it does not follow, an accumulator gives none of the edits it kept.
        var detail = SessionDetailAccumulator(maxEvents: 10, followingFile: file)
        _ = detail.recordEdit(.write(before: nil, after: "a\n"), of: file, added: 1, removed: 0, date: nil, tool: "Write", provenance: nil, awaitsResult: false)
        #expect(detail.fileHistory(of: file).edits.count == 1)
        #expect(detail.fileHistory(of: other).path == other)
        #expect(detail.fileHistory(of: other).edits.isEmpty)
    }

    // MARK: Codex

    @Test func codexHunksKeepTheirHeaderNumbers() async throws {
        let diff = "--- a/App.swift\n+++ b/App.swift\n@@ -3,3 +3,4 @@ func a()\n kept\n-old\n+new\n+more\n@@ -20,2 +21,2 @@ let sum = a + b - c\n x\n-y\n+z"
        let history = try await codexHistory([
            fixtures.codexTurn(model: "gpt-6-astra", at: noon, cwd: "/repo"),
            fixtures.codexItem([
                "type": "FileChange",
                "id": "exec-1",
                "status": "completed",
                "changes": [file: ["type": "add", "content": "kept\nold\n"] as [String: Any]] as [String: Any],
            ], at: "2030-01-01T12:00:01.000Z"),
            fixtures.codexItem([
                "type": "FileChange",
                "id": "exec-2",
                "status": "failed",
                "changes": [
                    file: ["type": "update", "unified_diff": diff] as [String: Any],
                    "/repo/Sources/Other.swift": ["type": "add", "content": "other\n"] as [String: Any],
                ] as [String: Any],
            ], at: "2030-01-01T12:00:02.000Z"),
            fixtures.codexCustomToolCall(
                "apply_patch",
                input: "*** Begin Patch\n*** Update File: Sources/App.swift\n@@ func b()\n-a\n\n+b\n@@ func c()\n-p\n+q\n"
                    + "*** Update File: Sources/App.swift\n@@\n-s\n+t\n*** End Patch",
                callID: "p1",
                at: "2030-01-01T12:00:03.000Z"
            ),
            fixtures.codexCustomToolCall(
                "apply_patch",
                input: "*** Begin Patch\n*** Add File: Sources/App.swift\n+again\n*** End Patch",
                callID: "p2",
                at: "2030-01-01T12:00:04.000Z"
            ),
        ]).history

        #expect(history.edits.map(\.tool) == ["apply_patch", "apply_patch", "apply_patch", "apply_patch"])
        #expect(history.edits.map(\.failed) == [false, true, false, false])
        #expect(history.edits.map(\.hunks) == [
            [SessionDiffHunk(lines: [line(.added, "kept"), line(.added, "old")], isWrittenContent: true)],
            [
                SessionDiffHunk(lines: [line(.context, "kept", 3, 3), line(.removed, "old", 4), line(.added, "new", nil, 4), line(.added, "more", nil, 5)]),
                SessionDiffHunk(lines: [line(.context, "x", 20, 21), line(.removed, "y", 21), line(.added, "z", nil, 22)]),
            ],
            // The model's own patch names no line numbers; its two sections of the file make one edit.
            [
                SessionDiffHunk(lines: [line(.removed, "a"), line(.context, ""), line(.added, "b")]),
                SessionDiffHunk(lines: [line(.removed, "p"), line(.added, "q")]),
                SessionDiffHunk(lines: [line(.removed, "s"), line(.added, "t")]),
            ],
            [SessionDiffHunk(lines: [line(.added, "again")], isWrittenContent: true)],
        ])
        #expect(history.edits.map(\.linesAdded) == [2, 3, 3, 1])
        #expect(history.edits.map(\.linesRemoved) == [0, 2, 3, 0])
    }

    // MARK: Limits

    @Test func aMalformedPatchGetsNoLinesOutsideItsFileSections() async throws {
        // Codex rejects such patches, and the rollout keeps them as the model wrote them.
        let (history, detail) = try await codexHistory([
            fixtures.codexTurn(model: "gpt-6-astra", at: noon, cwd: "/repo"),
            fixtures.codexCustomToolCall("apply_patch", input: "*** Begin Patch\n+no file named\n*** End Patch", callID: "p1", at: noon),
            fixtures.codexCustomToolCall(
                "apply_patch",
                input: "*** Begin Patch\n*** Delete File: Sources/App.swift\n*** Move to: Sources/Moved.swift\n-old\n+new\n*** End Patch",
                callID: "p2",
                at: noon
            ),
            fixtures.codexCustomToolCall(
                "apply_patch",
                input: "*** Begin Patch\n*** Update File: Sources/App.swift\n*** Move to: \n@@\n-a\n+b\n*** Add File: \n+no path named\n*** End Patch",
                callID: "p3",
                at: noon
            ),
        ])

        #expect(history.edits.map(\.hunks) == [[], [SessionDiffHunk(lines: [line(.removed, "a"), line(.added, "b")])]])
        #expect(history.edits.map(\.linesAdded) == [0, 1])
        #expect(history.edits.map(\.linesRemoved) == [0, 1])
        #expect(detail.filesTouched == [SessionFileEdits(path: file, edits: 2, linesAdded: 1, linesRemoved: 1)])
    }

    @Test func aCodexChangeShowsADeletedFilesTextAndFollowsAMove() async throws {
        let history = try await codexHistory([
            fixtures.codexTurn(model: "gpt-6-astra", at: noon, cwd: "/repo"),
            fixtures.codexItem([
                "type": "FileChange",
                "id": "exec-1",
                "status": "completed",
                "changes": ["/repo/Sources/Old.swift": ["type": "update", "unified_diff": "@@ -1 +1 @@\n-a\n+b", "move_path": file] as [String: Any]] as [String: Any],
            ], at: "2030-01-01T12:00:01.000Z"),
            // The first hunk of an update may come without its `@@` line.
            fixtures.codexCustomToolCall("apply_patch", input: "*** Begin Patch\n*** Update File: Sources/App.swift\n-b\n+c\n*** End Patch", callID: "p1", at: "2030-01-01T12:00:02.000Z"),
            fixtures.codexItem([
                "type": "FileChange",
                "id": "exec-2",
                "status": "completed",
                "changes": [file: ["type": "delete", "content": "c\nd\n"] as [String: Any]] as [String: Any],
            ], at: "2030-01-01T12:00:03.000Z"),
        ]).history

        #expect(history.edits.map(\.hunks) == [
            [SessionDiffHunk(lines: [line(.removed, "a", 1), line(.added, "b", nil, 1)])],
            [SessionDiffHunk(lines: [line(.removed, "b"), line(.added, "c")])],
            [SessionDiffHunk(lines: [line(.removed, "c"), line(.removed, "d")])],
        ])
        #expect(history.edits.map(\.linesRemoved) == [1, 1, 2])
    }

    @Test func theNewestEditsAreKept() async throws {
        let edits = (0...SessionDetailReader.maxFileEdits).map { edit("e\($0)", "a", "b") }
        let history = try await claudeHistory(edits).history

        #expect(history.edits.count == SessionDetailReader.maxFileEdits)
        #expect(history.droppedEdits == 1)
        #expect(history.edits.first?.number == 2)
        #expect(history.edits.last?.number == SessionDetailReader.maxFileEdits + 1)
    }

    @Test func theNewestEditsAreKeptAcrossTranscripts() async throws {
        let edits = (0..<SessionDetailReader.maxFileEdits).map { edit("e\($0)", "a", "b", at: "2030-01-01T11:00:00.000Z") }
        // The subagent's edit is read last but made first: it is the one left out.
        let history = try await claudeHistory(edits, subagents: [[edit("s1", "x", "y", at: "2030-01-01T10:00:00.000Z", agent: "Explore")]]).history

        #expect(history.droppedEdits == 1)
        #expect(history.edits.count == SessionDetailReader.maxFileEdits)
        #expect(!history.edits.contains { $0.provenance == "Explore" })
        #expect(history.edits.first?.number == 2)
    }

    @Test func diffLinesAreCappedPerFile() async throws {
        let manyLines = String(repeating: "x\n", count: 70_000)
        let history = try await claudeHistory([
            edit("e1", "", manyLines, at: "2030-01-01T10:00:00.000Z"),
            edit("e2", "", manyLines, at: "2030-01-01T10:01:00.000Z"),
            edit("e3", "", manyLines, at: "2030-01-01T10:02:00.000Z"),
        ]).history

        // 210,000 lines do not fit in 200,000: the oldest edit goes.
        #expect(history.droppedEdits == 1)
        #expect(history.edits.map(\.number) == [2, 3])
        #expect(history.edits.map { $0.hunks.flatMap(\.lines).count } == [70_000, 70_000])
        let full = String(repeating: "x\n", count: SessionDetailReader.maxFileDiffLines)
        let exact = try await claudeHistory([edit("e1", "", full)]).history
        #expect(exact.droppedEdits == 0)
        #expect(exact.edits.map { $0.hunks.flatMap(\.lines).count } == [SessionDetailReader.maxFileDiffLines])
    }

    @Test func anEditOverTheTextLimitKeepsAPlaceholder() async throws {
        let atLimit = String(repeating: "y", count: SessionDetailReader.maxEditTextBytes)
        let mebibyte = 1 << 20
        let history = try await claudeHistory([
            // The limit counts the texts on both sides of an edit.
            edit("e1", "", atLimit),
            edit("e2", "a", atLimit),
            fixtures.claudeToolUse("Read", id: "r1", input: fixtures.object(["file_path": file]), at: noon),
            fixtures.claudeReadResult(for: "r1", path: file, content: String(repeating: "r", count: mebibyte), at: noon),
            fixtures.claudeToolUse("Write", id: "w1", input: fixtures.object(["file_path": file, "content": String(repeating: "w", count: mebibyte + 1)]), at: noon),
            // Small texts, but the change the result records is at or over the limit.
            edit("e3", "c", "d"),
            fixtures.claudeEditResult(for: "e3", path: file, hunks: [(oldStart: 1, newStart: 1, lines: ["+" + String(atLimit.dropFirst())])], at: noon),
            edit("e4", "c", "d"),
            fixtures.claudeEditResult(for: "e4", path: file, hunks: [(oldStart: 1, newStart: 1, lines: ["+" + atLimit])], at: noon),
        ]).history
        let codex = try await codexHistory([
            fixtures.codexTurn(model: "gpt-6-astra", at: noon, cwd: "/repo"),
            fixtures.codexItem([
                "type": "FileChange",
                "id": "x1",
                "status": "completed",
                "changes": [file: ["type": "add", "content": atLimit + "y"] as [String: Any]] as [String: Any],
            ], at: noon),
        ]).history

        let placeholder = SessionDiffHunk(lines: [], isTooLarge: true)
        #expect(history.edits.map(\.hunks) == [
            [SessionDiffHunk(lines: [line(.added, atLimit)])],
            [placeholder],
            [placeholder],
            [SessionDiffHunk(lines: [line(.added, String(atLimit.dropFirst()), nil, 1)])],
            [placeholder],
        ])
        #expect(history.edits.map(\.linesAdded) == [1, 1, 1, 1, 1])
        #expect(codex.edits.map(\.hunks) == [[placeholder]])
    }

    @Test func anEditWithMoreLinesThanAHistoryHoldsKeepsAPlaceholder() async throws {
        let tooManyLines = String(repeating: "z\n", count: SessionDetailReader.maxFileDiffLines + 1)
        let history = try await claudeHistory([edit("e1", "a", "b"), edit("e2", "", tooManyLines), edit("e3", "c", "d")]).history

        #expect(history.edits.map(\.hunks) == [
            [SessionDiffHunk(lines: [line(.removed, "a"), line(.added, "b")])],
            [SessionDiffHunk(lines: [], isTooLarge: true)],
            [SessionDiffHunk(lines: [line(.removed, "c"), line(.added, "d")])],
        ])
        #expect(history.edits.map(\.linesAdded) == [1, SessionDetailReader.maxFileDiffLines + 1, 1])
        #expect(history.droppedEdits == 0)
    }

    @Test func aNotebookEditShowsItsCellsSources() async throws {
        let notebook = "/repo/analysis.ipynb"
        let atLimit = String(repeating: "y", count: SessionDetailReader.maxEditTextBytes)
        let history = try await claudeHistory([
            fixtures.claudeToolUse(
                "NotebookEdit",
                id: "n1",
                input: fixtures.object(["notebook_path": notebook, "old_source": "print(1)", "new_source": "print(1)\nprint(2)"]),
                at: noon
            ),
            // Both sources count toward the limit.
            fixtures.claudeToolUse(
                "NotebookEdit",
                id: "n2",
                input: fixtures.object(["notebook_path": notebook, "old_source": "a", "new_source": atLimit]),
                at: noon
            ),
        ], of: notebook).history

        #expect(history.edits.map(\.tool) == ["NotebookEdit", "NotebookEdit"])
        #expect(history.edits.map(\.hunks) == [
            [SessionDiffHunk(lines: [line(.context, "print(1)"), line(.added, "print(2)")])],
            [SessionDiffHunk(lines: [], isTooLarge: true)],
        ])
    }

    // MARK: Alignment

    @Test func alignmentsRebuildTheNewTextWithTheFewestChanges() {
        var generator = SeededGenerator(seed: 7)
        let differ = LineDiffer()
        for _ in 0..<500 {
            let old = (0..<Int.random(in: 0...12, using: &generator)).map { _ in Substring(["a", "b", "c", "d"].randomElement(using: &generator)!) }
            let new = (0..<Int.random(in: 0...12, using: &generator)).map { _ in Substring(["a", "b", "c", "d"].randomElement(using: &generator)!) }
            let runs = differ.runs(from: old, to: new)

            var rebuilt: [Substring] = []
            var oldIndex = 0
            var newIndex = 0
            var changes = 0
            for run in runs {
                switch run {
                case let .same(count):
                    #expect(Array(old[oldIndex..<(oldIndex + count)]) == Array(new[newIndex..<(newIndex + count)]))
                    rebuilt += old[oldIndex..<(oldIndex + count)]
                    oldIndex += count
                    newIndex += count
                case let .removed(count):
                    oldIndex += count
                    changes += count
                case let .added(count):
                    rebuilt += new[newIndex..<(newIndex + count)]
                    newIndex += count
                    changes += count
                }
            }
            #expect(rebuilt == new)
            #expect(oldIndex == old.count)
            // Tidy: neighbors differ in kind, and a change lists its removed lines first.
            let untidy = zip(runs, runs.dropFirst()).contains { pair in
                switch pair {
                case (.same, .same), (.removed, .removed), (.added, .added), (.added, .removed): return true
                default: return false
                }
            }
            #expect(!untidy)
            #expect(changes == old.count + new.count - 2 * longestCommonSubsequence(old, new))
        }
    }

    /// Length of the longest common subsequence, by dynamic programming: the reference for the differ.
    private func longestCommonSubsequence(_ old: [Substring], _ new: [Substring]) -> Int {
        var lengths = [[Int]](repeating: [Int](repeating: 0, count: new.count + 1), count: old.count + 1)
        for i in old.indices {
            for j in new.indices {
                lengths[i + 1][j + 1] = old[i] == new[j] ? lengths[i][j] + 1 : max(lengths[i][j + 1], lengths[i + 1][j])
            }
        }
        return lengths[old.count][new.count]
    }
}
