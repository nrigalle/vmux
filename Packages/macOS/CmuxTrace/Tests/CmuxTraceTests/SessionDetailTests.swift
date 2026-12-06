import Foundation
import Observation
import Testing
@testable import CmuxTrace

@Suite("Session detail")
struct SessionDetailTests {
    private let fixtures = TranscriptFixtures()
    private let reader = SessionDetailReader(claudeRateCard: .published, openAIRateCard: .published)
    private let utc = TimeZone(identifier: "UTC")!
    private let sessionID = "3a62c323-f105-4ba1-998d-89718e7ef034"
    /// Dated after every fixture file is created, so no response counts as replayed history.
    private let noon = "2030-01-01T12:00:00.000Z"

    private func date(_ text: String) -> Date {
        TimestampParser().date(from: text)!
    }

    /// Writes a Claude transcript, and subagent transcripts beside it, where the index finds them.
    @discardableResult
    private func writeClaudeSession(_ lines: [String], subagents: [[String]] = [], in directory: TestDirectory) throws -> String {
        let project = "claude/projects/-Users-me-project"
        for (number, subagent) in subagents.enumerated() {
            try directory.write(subagent, to: "\(project)/\(sessionID)/subagents/agent-\(number).jsonl")
        }
        return try directory.write(lines, to: "\(project)/\(sessionID).jsonl")
    }

    private func summary(_ provider: SessionProvider, path: String) -> SessionSummary {
        SessionSummary(
            id: SessionID(provider: provider, nativeID: sessionID),
            automaticTitle: nil,
            firstPrompt: nil,
            cwd: nil,
            gitBranch: nil,
            model: nil,
            startedAt: nil,
            lastActivityAt: date(noon),
            usage: PricedUsage(),
            contextTokens: nil,
            toolCalls: nil,
            transcriptPath: path,
            hasSkippedLines: false
        )
    }

    private func readClaude(_ lines: [String], subagents: [[String]] = []) async throws -> SessionDetail {
        let directory = try TestDirectory()
        let path = try writeClaudeSession(lines, subagents: subagents, in: directory)
        return try await reader.read(summary(.claude, path: path))
    }

    private func readCodex(_ lines: [String]) async throws -> SessionDetail {
        let directory = try TestDirectory()
        let path = try directory.write(lines, to: "rollout-2030-01-01T11-00-00-thread-1.jsonl")
        return try await reader.read(summary(.codex, path: path))
    }

    private func tool(_ name: String, _ id: String, _ input: String, sidechain: Bool = false) -> String {
        fixtures.claudeToolUse(name, id: id, input: input, at: noon, sidechain: sidechain)
    }

    private func expectValues(_ points: [SessionDetailPoint], _ expected: [Double], sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(points.count == expected.count, sourceLocation: sourceLocation)
        for (point, value) in zip(points, expected) {
            #expect(abs(point.value - value) < 1e-9, "\(point.value) is not \(value)", sourceLocation: sourceLocation)
        }
    }

    // MARK: Claude

    @Test func toolCallsAreSummarizedByWhatTheyActOn() async throws {
        let calls: [(name: String, input: String, summary: String)] = [
            ("Bash", fixtures.object(["command": "npm test\n  --watch", "description": "Run tests"]), "npm test --watch"),
            ("Read", fixtures.object(["file_path": "/repo/a.swift", "limit": 20]), "/repo/a.swift"),
            ("Edit", fixtures.object(["replace_all": false, "file_path": "/repo/b.swift", "old_string": "a", "new_string": "b"]), "/repo/b.swift"),
            ("Write", fixtures.object(["content": "c", "file_path": "/repo/c.swift"]), "/repo/c.swift"),
            ("MultiEdit", fixtures.object(["file_path": "/repo/d.swift", "edits": [] as [Any]]), "/repo/d.swift"),
            ("NotebookEdit", fixtures.object(["new_source": "x", "notebook_path": "/repo/e.ipynb"]), "/repo/e.ipynb"),
            ("Grep", fixtures.object(["path": "/repo", "pattern": "TODO"]), "TODO"),
            ("Glob", fixtures.object(["path": "/repo", "pattern": "**/*.swift"]), "**/*.swift"),
            ("WebFetch", fixtures.object(["prompt": "Summarize", "url": "https://example.com/doc"]), "https://example.com/doc"),
            ("Task", fixtures.object(["prompt": "Look everywhere", "description": "Find usages"]), "Find usages"),
            ("Agent", fixtures.object(["subagent_type": "Explore", "description": "Map the code"]), "Map the code"),
            ("mcp__brain__brain_search", fixtures.object(["top_k": 5, "query": "cache design", "context": "cmux"]), "cache design"),
            ("Skill", fixtures.object(["skill": "review", "force": true]), "review"),
            ("TodoWrite", fixtures.object(["todos": [["content": "Ship"]] as [Any]]), ""),
            ("Bash", fixtures.object(["command": String(repeating: "y", count: 250)]), String(repeating: "y", count: 200)),
        ]
        let detail = try await readClaude(calls.enumerated().map { tool($0.element.name, "toolu_\($0.offset)", $0.element.input) })

        #expect(detail.events.map(\.tool) == calls.map { $0.name })
        #expect(detail.events.map(\.summary) == calls.map { $0.summary })
        #expect(detail.toolCalls == calls.count)
        #expect(detail.toolStats.map(\.name) == [
            "Bash", "Agent", "Edit", "Glob", "Grep", "MultiEdit", "NotebookEdit", "Read", "Skill", "Task", "TodoWrite",
            "WebFetch", "Write", "mcp__brain__brain_search",
        ])
        #expect(detail.toolStats.map(\.calls) == [2] + Array(repeating: 1, count: 13))
        // Every call here was sent with no prompt tokens, which says nothing about the context.
        #expect(detail.contextTimeline.isEmpty)
    }

    @Test func failuresComeFromErroredToolResults() async throws {
        let detail = try await readClaude([
            tool("Bash", "toolu_1", fixtures.object(["command": "make"])),
            tool("Bash", "toolu_2", fixtures.object(["command": "make test"])),
            tool("Read", "toolu_3", fixtures.object(["file_path": "/repo/x"]), sidechain: true),
            fixtures.claudeResult(for: "toolu_1", at: noon, isError: true),
            fixtures.claudeResult(for: "toolu_2", at: noon),
            fixtures.claudeResult(for: "toolu_3", at: noon, isError: true, sidechain: true),
            fixtures.claudeResult(for: "toolu_1", at: noon, isError: true),
            fixtures.claudeResult(for: "toolu_9", at: noon, isError: true),
        ])

        #expect(detail.events.map(\.summary) == ["make", "make test"])
        #expect(detail.events.map(\.failed) == [true, false])
        #expect(detail.toolCalls == 3)
        #expect(detail.failedToolCalls == 2)
        #expect(detail.toolStats == [
            SessionToolStat(name: "Bash", calls: 2, failures: 1),
            SessionToolStat(name: "Read", calls: 1, failures: 1),
        ])
    }

    @Test func streamedResponsesCountOnceInBothTimelines() async throws {
        let detail = try await readClaude([
            fixtures.claudeAssistant(id: "m1", at: "2030-01-01T10:00:00.000Z", input: 1_000_000, output: 10),
            fixtures.claudeAssistant(id: "m1", at: "2030-01-01T10:00:01.000Z", input: 1_000_000, output: 20),
            fixtures.claudeAssistant(id: "m1", at: "2030-01-01T10:00:02.000Z", input: 1_000_000, output: 50_000),
            fixtures.claudeAssistant(id: "s1", request: "req_s", at: "2030-01-01T10:00:30.000Z", input: 3_000_000, sidechain: true),
            fixtures.claudeAssistant(id: "m2", request: "req_2", at: "2030-01-01T10:01:00.000Z", input: 1_000, cacheRead: 500_000, cacheWrite1h: 100_000),
        ])

        // Opus 5.5: $4/M input, $20/M output, $0.2/M cache reads, $8/M one-hour cache writes.
        #expect(detail.contextTimeline == [
            SessionDetailPoint(date: date("2030-01-01T10:00:00.000Z"), value: 1_000_000),
            SessionDetailPoint(date: date("2030-01-01T10:01:00.000Z"), value: 601_000),
        ])
        #expect(detail.costTimeline.map(\.date) == [
            date("2030-01-01T10:00:00.000Z"),
            date("2030-01-01T10:00:30.000Z"),
            date("2030-01-01T10:01:00.000Z"),
        ])
        expectValues(detail.costTimeline, [5, 17, 17.904])
    }

    @Test func costTimelineEndsAtTheIndexTotalWithSubagentsAndReplayedHistory() async throws {
        let directory = try TestDirectory()
        try writeClaudeSession([
            fixtures.claudeAssistant(id: "old", request: "req_old", at: "2020-01-01T09:00:00.000Z", input: 1_000_000),
            fixtures.claudeUser("Ship the cache release", at: "2030-01-01T10:00:00.000Z"),
            fixtures.claudeAssistant(id: "m1", request: "req_m1", at: "2030-01-01T10:00:05.000Z", input: 1_000_000, output: 10),
            fixtures.claudeToolUse(
                "Bash",
                id: "toolu_1",
                input: fixtures.object(["command": "make"]),
                at: "2030-01-01T10:00:06.000Z",
                message: "m1",
                promptTokens: 1_000_000,
                output: 50_000
            ),
            fixtures.claudeResult(for: "toolu_1", at: "2030-01-01T10:00:07.000Z", isError: true),
            fixtures.claudeAssistant(id: nil, at: "2030-01-01T10:02:00.000Z", input: 2_000_000),
            fixtures.claudeAssistant(id: "m2", request: "req_2", at: "2030-01-01T10:05:00.000Z", input: 1_000, cacheRead: 500_000, cacheWrite1h: 100_000),
        ], subagents: [[
            // Not flagged as sidechain, so only the file tells these lines apart from the session's own.
            fixtures.claudeUser("Explore the cache", at: "2030-01-01T10:02:30.000Z"),
            fixtures.claudeToolUse(
                "Write",
                id: "toolu_s",
                input: fixtures.object(["file_path": "/repo/notes.txt", "content": "a\nb\n"]),
                at: "2030-01-01T10:03:00.000Z",
                message: "s1",
                promptTokens: 1_000_000
            ),
            fixtures.claudeResult(for: "toolu_s", at: "2030-01-01T10:03:01.000Z"),
            fixtures.claudeCompaction(at: "2030-01-01T10:03:30.000Z"),
        ]], in: directory)
        let index = SessionIndex(configuration: SessionIndexConfiguration(
            claudeHomes: [directory.url.appendingPathComponent("claude")],
            codexHome: nil,
            timeZone: utc,
            cacheURL: nil
        ))
        await index.refresh()
        let summary = try #require(await index.snapshot.sessions.first)
        let detail = try await reader.read(summary)

        // m1 is $5, the unmergeable line $8, the subagent $4 plus one output token, m2 $0.904;
        // the replayed response is left out, as the index leaves it out. The subagent's calls and
        // edits count, while its prompt, compaction and context stay off the session's charts.
        #expect(detail.costTimeline.map(\.date) == [
            date("2030-01-01T10:00:05.000Z"),
            date("2030-01-01T10:02:00.000Z"),
            date("2030-01-01T10:03:00.000Z"),
            date("2030-01-01T10:05:00.000Z"),
        ])
        expectValues(detail.costTimeline, [5, 13, 17.00002, 17.90402])
        #expect(abs((detail.costTimeline.last?.value ?? 0) - summary.usage.cost.usd) < 1e-9)
        expectValues(detail.contextTimeline, [1_000_000, 2_000_000, 601_000])
        #expect(detail.toolCalls == summary.toolCalls)
        #expect(detail.failedToolCalls == 1)
        #expect(detail.events.map(\.kind) == [.prompt, .toolCall])
        #expect(detail.filesTouched == [SessionFileEdits(path: "/repo/notes.txt", edits: 1, linesAdded: 2, linesRemoved: 0)])
        #expect(detail.startedAt == date("2020-01-01T09:00:00.000Z"))
        #expect(detail.endedAt == date("2030-01-01T10:05:00.000Z"))
    }

    @Test func copiedHistoryCountsWhenTheFileHasNoResponseOfItsOwn() async throws {
        let directory = try TestDirectory()
        try writeClaudeSession([
            fixtures.claudeAssistant(id: "a", request: "req_a", at: "2020-01-01T09:00:00.000Z", input: 1_000_000),
            fixtures.claudeAssistant(id: "b", request: "req_b", at: "2020-01-01T09:05:00.000Z", input: 2_000_000),
        ], in: directory)
        let index = SessionIndex(configuration: SessionIndexConfiguration(
            claudeHomes: [directory.url.appendingPathComponent("claude")],
            codexHome: nil,
            timeZone: utc,
            cacheURL: nil
        ))
        await index.refresh()
        let summary = try #require(await index.snapshot.sessions.first)
        let detail = try await reader.read(summary)

        expectValues(detail.costTimeline, [4, 12])
        #expect(abs((detail.costTimeline.last?.value ?? 0) - summary.usage.cost.usd) < 1e-9)
        expectValues(detail.contextTimeline, [1_000_000, 2_000_000])
    }

    @Test func editsCountTheLinesTheyChange() async throws {
        let detail = try await readClaude([
            tool("Read", "r1", fixtures.object(["file_path": "/repo/a.swift"])),
            fixtures.claudeReadResult(for: "r1", path: "/repo/a.swift", content: "one\ntwo\nthree\n", at: noon),
            tool("Write", "w1", fixtures.object(["file_path": "/repo/a.swift", "content": "one\n2\nthree\nfour\n"])),
            tool("Edit", "e1", fixtures.object(["file_path": "/repo/b.swift", "old_string": "alpha\nbeta\ngamma", "new_string": "alpha\nBETA\ngamma\ndelta"])),
            tool("MultiEdit", "m1", fixtures.object([
                "file_path": "/repo/c.swift",
                "edits": [["old_string": "x", "new_string": "y"], ["old_string": "p\nq", "new_string": "p"]] as [Any],
            ])),
            tool("Write", "w2", fixtures.object(["file_path": "/repo/new.swift", "content": "a\nb\n"])),
            tool("Write", "w3", fixtures.object(["file_path": "/repo/new.swift", "content": "a\nc\n"])),
            tool("Read", "r2", fixtures.object(["file_path": "/repo/d.swift", "offset": 5])),
            fixtures.claudeReadResult(for: "r2", path: "/repo/d.swift", content: "tail\n", startLine: 5, totalLines: 6, at: noon),
            tool("Write", "w4", fixtures.object(["file_path": "/repo/d.swift", "content": "x\n"])),
            tool("Read", "r3", fixtures.object(["file_path": "/repo/e.swift"])),
            fixtures.claudeReadResult(for: "r3", path: "/repo/e.swift", content: "k\nl\n", at: noon),
            tool("Edit", "e2", fixtures.object(["file_path": "/repo/e.swift", "old_string": "l", "new_string": "m"])),
            tool("Write", "w5", fixtures.object(["file_path": "/repo/e.swift", "content": "k\nm\nn\n"])),
            tool("Read", "r4", fixtures.object(["file_path": "/repo/f.swift", "limit": 2])),
            fixtures.claudeReadResult(for: "r4", path: "/repo/f.swift", content: "u\nv", totalLines: 9, at: noon),
            tool("Write", "w6", fixtures.object(["file_path": "/repo/f.swift", "content": "u\nw\n"])),
            tool("Read", "r5", fixtures.object(["file_path": "/repo/g.swift"])),
            fixtures.claudeReadResult(for: "r5", path: "/repo/g.swift", content: "p\nq", truncated: true, at: noon),
            tool("Write", "w7", fixtures.object(["file_path": "/repo/g.swift", "content": "p\nr\n"])),
            tool("Read", "r6", fixtures.object(["file_path": "/repo/h.swift"])),
            fixtures.claudeReadResult(for: "r6", path: "/repo/h.swift", content: "a\nx\nx\n", at: noon),
            tool("Edit", "e3", fixtures.object(["file_path": "/repo/h.swift", "old_string": "x", "new_string": "y", "replace_all": true])),
            tool("Write", "w8", fixtures.object(["file_path": "/repo/h.swift", "content": "a\ny\ny\nz\n"])),
            tool("NotebookEdit", "n1", fixtures.object(["notebook_path": "/repo/n.ipynb", "new_source": "print(1)\nprint(2)"])),
        ])

        // Only whole reads and writes tell a file's text: the partial and truncated reads leave
        // f.swift and g.swift unknown, so their writes add every line and remove none.
        #expect(detail.filesTouched == [
            SessionFileEdits(path: "/repo/new.swift", edits: 2, linesAdded: 3, linesRemoved: 1),
            SessionFileEdits(path: "/repo/a.swift", edits: 1, linesAdded: 2, linesRemoved: 1),
            SessionFileEdits(path: "/repo/b.swift", edits: 1, linesAdded: 2, linesRemoved: 1),
            SessionFileEdits(path: "/repo/c.swift", edits: 1, linesAdded: 1, linesRemoved: 2),
            SessionFileEdits(path: "/repo/e.swift", edits: 2, linesAdded: 2, linesRemoved: 1),
            SessionFileEdits(path: "/repo/h.swift", edits: 2, linesAdded: 2, linesRemoved: 1),
            SessionFileEdits(path: "/repo/f.swift", edits: 1, linesAdded: 2, linesRemoved: 0),
            SessionFileEdits(path: "/repo/g.swift", edits: 1, linesAdded: 2, linesRemoved: 0),
            SessionFileEdits(path: "/repo/n.ipynb", edits: 1, linesAdded: 2, linesRemoved: 0),
            SessionFileEdits(path: "/repo/d.swift", edits: 1, linesAdded: 1, linesRemoved: 0),
        ])
        #expect(detail.linesAdded == 19)
        #expect(detail.linesRemoved == 7)
        #expect(detail.memoryEdits.isEmpty)
    }

    @Test func memoryFilesAreKeptApartFromProjectFiles() async throws {
        let memory = [
            "/Users/me/.claude/CLAUDE.md",
            "/Users/me/.claude/projects/-repo/memory/MEMORY.md",
            "/Users/me/.claude/projects/-repo/memory/notes.md",
            "/repo/CLAUDE.md",
            "/repo/docs/AGENTS.md",
        ]
        let project = [
            "/Users/me/.claude/plugins/review/memory/notes.md",
            "/Users/me/.claude/projects/-repo/notes.md",
            "/repo/CLAUDE.md.orig",
            "/repo/main.swift",
            "/repo/memory/plan.md",
        ]
        let detail = try await readClaude((memory + project).enumerated().map { number, path in
            tool("Edit", "e\(number)", fixtures.object(["file_path": path, "old_string": "a", "new_string": "b"]))
        })

        #expect(detail.memoryEdits.map(\.path) == memory)
        #expect(detail.filesTouched.map(\.path) == project)
        #expect(detail.linesAdded == 10)
        #expect(detail.linesRemoved == 10)
    }

    @Test func theTimelineKeepsTheNewestEvents() async throws {
        var lines = [tool("Bash", "first", fixtures.object(["command": "make"]))]
        lines += (1...2_003).map { fixtures.claudeUser("prompt \($0)", at: noon) }
        lines.append(tool("Bash", "last", fixtures.object(["command": "make test"])))
        lines.append(fixtures.claudeResult(for: "first", at: noon, isError: true))
        lines.append(fixtures.claudeResult(for: "last", at: noon, isError: true))
        let detail = try await readClaude(lines)

        #expect(detail.events.count == SessionDetailReader.maxEvents)
        #expect(detail.droppedEvents == 2_005 - SessionDetailReader.maxEvents)
        #expect(detail.events.first?.id == 5)
        #expect(detail.events.first?.summary == "prompt 5")
        #expect(detail.events.last?.id == 2_004)
        #expect(detail.events.filter(\.failed).map(\.id) == [2_004])
        #expect(detail.failedToolCalls == 2)
    }

    // MARK: Codex

    @Test func applyPatchCountsLinesPerFile() async throws {
        let patch = """
        *** Begin Patch
        *** Add File: src/new.swift
        +line 1
        +line 2
        *** Update File: src/old.swift
        *** Move to: src/renamed.swift
        @@ func a()
         context
        -removed
        +added
        +added too
        *** Delete File: /abs/gone.swift
        *** End Patch
        """
        let functionPatch = "*** Begin Patch\n*** Update File: ../lib/x.swift\n@@\n-a\n-b\n+c\n*** End of File\n*** End Patch"
        let detail = try await readCodex([
            fixtures.codexMeta(id: "thread-1", at: "2030-01-01T11:00:00.000Z", cwd: "/work/app"),
            fixtures.codexTurn(model: "gpt-6-astra", at: "2030-01-01T11:00:01.000Z", cwd: "/work/app"),
            fixtures.codexCustomToolCall("apply_patch", input: patch, callID: "p1", at: "2030-01-01T11:00:02.000Z"),
            fixtures.codexFunctionCall("apply_patch", arguments: fixtures.object(["input": functionPatch]), callID: "p2", at: "2030-01-01T11:00:03.000Z"),
        ])

        #expect(detail.events.map(\.summary) == ["src/new.swift, src/renamed.swift, /abs/gone.swift", "../lib/x.swift"])
        #expect(detail.filesTouched == [
            SessionFileEdits(path: "/work/app/src/renamed.swift", edits: 1, linesAdded: 2, linesRemoved: 1),
            SessionFileEdits(path: "/work/lib/x.swift", edits: 1, linesAdded: 1, linesRemoved: 2),
            SessionFileEdits(path: "/work/app/src/new.swift", edits: 1, linesAdded: 2, linesRemoved: 0),
            SessionFileEdits(path: "/abs/gone.swift", edits: 1, linesAdded: 0, linesRemoved: 0),
        ])
        #expect(detail.linesAdded == 5)
        #expect(detail.linesRemoved == 3)
        #expect(detail.toolStats == [SessionToolStat(name: "apply_patch", calls: 2, failures: 0)])
    }

    @Test func execFailuresComeFromExitCodesAndErrors() async throws {
        let detail = try await readCodex([
            fixtures.codexFunctionCall("exec_command", arguments: fixtures.object(["cmd": "swift build", "workdir": "/work"]), callID: "c1", at: noon),
            fixtures.codexCallOutput(for: "c1", output: "Chunk ID: 1\nWall time: 0.5 seconds\nProcess exited with code 1\nOriginal token count: 3\nOutput:\nerror", at: noon),
            fixtures.codexFunctionCall("exec_command", arguments: fixtures.object(["cmd": "cat log.txt"]), callID: "c2", at: noon),
            // Still running: no exit code yet, whatever the command printed.
            fixtures.codexCallOutput(for: "c2", output: "Chunk ID: 2\nWall time: 0.1 seconds\nProcess running with session ID 7\nOutput:\nExit code: 1", at: noon),
            fixtures.codexFunctionCall("shell", arguments: fixtures.object(["command": ["bash", "-lc", "make test"]]), callID: "c3", at: noon),
            fixtures.codexCallOutput(for: "c3", output: #"{"output":"FAIL","metadata":{"exit_code":2,"duration_seconds":0.3}}"#, at: noon),
            fixtures.codexFunctionCall("shell_command", arguments: fixtures.object(["workdir": "/work", "command": "ls -la"]), callID: "c4", at: noon),
            fixtures.codexCallOutput(for: "c4", output: "Exit code: 0\nWall time: 0.1 seconds\nOutput:\ntotal 0", at: noon),
            fixtures.codexCustomToolCall("apply_patch", input: "*** Begin Patch\n*** Delete File: /work/a.txt\n*** End Patch", callID: "c5", at: noon),
            fixtures.codexCallOutput(for: "c5", output: "Exit code: 1\nWall time: 0 seconds\nOutput:\nverification failed", at: noon, custom: true),
            fixtures.codexFunctionCall("update_plan", arguments: fixtures.object(["explanation": "Build first", "plan": [] as [Any]]), callID: "c6", at: noon),
            fixtures.codexCallOutput(for: "c6", output: "Plan updated", at: noon, success: false),
        ])

        #expect(detail.events.map(\.summary) == ["swift build", "cat log.txt", "make test", "ls -la", "/work/a.txt", "Build first"])
        #expect(detail.events.map(\.failed) == [true, false, true, false, true, true])
        #expect(detail.failedToolCalls == 4)
        #expect(detail.toolStats == [
            SessionToolStat(name: "exec_command", calls: 2, failures: 1),
            SessionToolStat(name: "apply_patch", calls: 1, failures: 1),
            SessionToolStat(name: "shell", calls: 1, failures: 1),
            SessionToolStat(name: "shell_command", calls: 1, failures: 0),
            SessionToolStat(name: "update_plan", calls: 1, failures: 1),
        ])
    }

    @Test func tokenCountsDriveBothTimelinesPricedLikeTheIndex() async throws {
        let directory = try TestDirectory()
        try directory.write([
            fixtures.codexMeta(id: "thread-1", at: "2030-01-01T11:00:00.000Z"),
            fixtures.codexTurn(model: "gpt-6-astra", at: "2030-01-01T11:00:01.000Z"),
            fixtures.codexUserItem("Review the reader", at: "2030-01-01T11:00:02.000Z"),
            fixtures.codexTokens(total: (100_000, 90_000, 10_000), last: (100_000, 90_000, 10_000), at: "2030-01-01T11:00:03.000Z"),
            fixtures.codexTokens(total: (100_000, 90_000, 10_000), last: (100_000, 90_000, 10_000), at: "2030-01-01T11:00:04.000Z"),
            // More than the latest request was added: an unsplit batch, while the request still sizes the context.
            fixtures.codexTokens(total: (400_000, 300_000, 40_000), last: (150_000, 110_000, 10_000), at: "2030-01-01T11:00:05.000Z"),
        ], to: "codex/sessions/2030/01/01/rollout-2030-01-01T11-00-00-thread-1.jsonl")
        let index = SessionIndex(configuration: SessionIndexConfiguration(
            claudeHomes: [],
            codexHome: directory.url.appendingPathComponent("codex"),
            timeZone: utc,
            cacheURL: nil
        ))
        await index.refresh()
        let summary = try #require(await index.snapshot.sessions.first)
        let detail = try await reader.read(summary)

        #expect(detail.contextTimeline == [
            SessionDetailPoint(date: date("2030-01-01T11:00:03.000Z"), value: 100_000),
            SessionDetailPoint(date: date("2030-01-01T11:00:05.000Z"), value: 150_000),
        ])
        // GPT-6 Astra: $10/M uncached input, $1/M cached input, $50/M output; the batch is
        // (300K, 210K cached, 30K), priced at short-context rates as the index prices it.
        #expect(detail.costTimeline.map(\.date) == [date("2030-01-01T11:00:03.000Z"), date("2030-01-01T11:00:05.000Z")])
        expectValues(detail.costTimeline, [0.69, 3.3])
        #expect(abs((detail.costTimeline.last?.value ?? 0) - summary.usage.cost.usd) < 1e-9)
        #expect(detail.events.map(\.summary) == ["Review the reader"])
        #expect(detail.startedAt == date("2030-01-01T11:00:02.000Z"))
        #expect(detail.endedAt == date("2030-01-01T11:00:05.000Z"))
    }

    // MARK: Reading

    @MainActor
    @Test(.timeLimit(.minutes(1)))
    func theModelReadsIndexedSessionsAtTheIndexRates() async throws {
        let directory = try TestDirectory()
        try writeClaudeSession([
            fixtures.claudeUser("Ship it", at: "2030-01-01T10:00:00.000Z"),
            fixtures.claudeAssistant(id: "m1", at: "2030-01-01T10:00:05.000Z", input: 1_000_000),
        ], in: directory)
        let stateDirectory = directory.url.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        let index = SessionIndex(configuration: SessionIndexConfiguration(
            claudeHomes: [directory.url.appendingPathComponent("claude")],
            codexHome: nil,
            timeZone: utc,
            cacheURL: nil
        ))
        // A dollar per million tokens of any kind, instead of the published $4 for this input.
        let flat = ClaudeTokenRates(input: 1, output: 1, cacheRead: 1, cacheWrite5m: 1, cacheWrite1h: 1)
        let card = ClaudeRateCard(
            verifiedOn: date(noon),
            models: [ClaudeModelPricing(key: "claude-opus-5-5", standard: [RatePeriod(rates: flat)], supportsUSInference: true)]
        )
        await index.setRateCards(claude: card, openAI: .published)
        let model = TraceSessionsModel(
            index: index,
            pinStore: SessionPinStore(fileURL: directory.url.appendingPathComponent("pins.json")),
            nameStore: SessionNameStore(fileURL: directory.url.appendingPathComponent("names.json")),
            placementDirectory: AgentHookSessionDirectory(stateDirectory: stateDirectory),
            watcher: TranscriptChangeWatcher(folders: []),
            timeZone: utc
        )
        model.start()
        defer { model.stop() }
        while model.snapshot.sessions.isEmpty {
            await withCheckedContinuation { continuation in
                withObservationTracking {
                    _ = model.snapshot
                } onChange: {
                    continuation.resume()
                }
            }
        }

        let detail = try #require(try await model.detail(for: SessionID(provider: .claude, nativeID: sessionID)))
        #expect(detail.events.map(\.summary) == ["Ship it"])
        expectValues(detail.costTimeline, [1])
        #expect(try await model.detail(for: SessionID(provider: .claude, nativeID: "unknown")) == nil)
    }

    @Test func anUnreadableSubagentTranscriptLeavesTheSessionReadable() async throws {
        let directory = try TestDirectory()
        let path = try writeClaudeSession([
            fixtures.claudeAssistant(id: "m1", at: "2030-01-01T10:00:05.000Z", input: 1_000_000),
        ], subagents: [[
            fixtures.claudeAssistant(id: "s1", at: "2030-01-01T10:01:00.000Z", input: 1_000_000, sidechain: true),
        ]], in: directory)
        let subagent = directory.url.appendingPathComponent("claude/projects/-Users-me-project/\(sessionID)/subagents/agent-0.jsonl").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: subagent)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: subagent) }

        expectValues(try await reader.read(summary(.claude, path: path)).costTimeline, [4])
        await #expect(throws: JSONLReader.ReadError.self) {
            try await reader.read(summary(.claude, path: directory.url.appendingPathComponent("missing.jsonl").path))
        }
    }

    @Test(arguments: SessionProvider.allCases)
    func aCancelledReadStops(provider: SessionProvider) async throws {
        let directory = try TestDirectory()
        let line = provider == .claude ? fixtures.claudeUser("Ship it", at: noon) : fixtures.codexUserItem("Ship it", at: noon)
        let path = try directory.write([line], to: "transcript.jsonl")
        let reader = self.reader
        let session = summary(provider, path: path)
        let read = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await reader.read(session)
        }
        await #expect(throws: CancellationError.self) { try await read.value }
    }

    // MARK: Helpers

    /// Lines added and removed, as one array for readable expectations.
    private func lineChanges(_ old: String, _ new: String, maxDistance: Int = 4_096) -> [Int] {
        let change = LineDiffer(maxDistance: maxDistance).changes(from: old, to: new)
        return [change.added, change.removed]
    }

    @Test func lineDifferCountsChangedLines() {
        let numbers = (1...50).map(String.init)
        var edited = numbers.filter { $0 != "10" }
        edited.insert("x", at: edited.firstIndex(of: "30")! + 1)
        edited[edited.firstIndex(of: "45")!] = "y"

        #expect(lineChanges("", "") == [0, 0])
        #expect(lineChanges("", "a\nb\n") == [2, 0])
        #expect(lineChanges("a\nb\n", "") == [0, 2])
        #expect(lineChanges("a\nb", "a\nb\n") == [0, 0])
        #expect(lineChanges("a\nb\nc", "a\nB\nc") == [1, 1])
        #expect(lineChanges("a\nb\nc\nd", "a\nc\nd\nb") == [1, 1])
        #expect(lineChanges("a\r\nb\r\n", "a\r\nc\r\n") == [1, 1])
        #expect(lineChanges(numbers.joined(separator: "\n"), edited.joined(separator: "\n")) == [2, 2])
        #expect(lineChanges("x\ny\nz", "z\ny\nx") == [2, 2])
        // Past its budget a part is replaced whole, as the Files tab draws it.
        #expect(lineChanges("x\ny\nz", "z\ny\nx", maxDistance: 1) == [3, 3])
        #expect(LineDiffer().lineCount(of: "a\nb") == 2)
        #expect(LineDiffer().lineCount(of: "a\nb\n") == 2)
        #expect(LineDiffer().lineCount(of: "\n") == 1)
        #expect(LineDiffer().lineCount(of: "") == 0)
    }

    @Test func toolCallRegistryForgetsTheOldestCalls() {
        var registry = ToolCallRegistry(capacity: 2)
        registry.register("a", tool: "Bash", eventID: 0)
        registry.register("b", tool: "Read", eventID: 1)
        registry.register("a", tool: "Bash", eventID: 0)
        registry.register("c", tool: "Grep", eventID: nil)

        #expect(!registry.contains("a"))
        #expect(registry.contains("b"))
        #expect(registry.contains("c"))
        #expect(registry.markFailed("b")?.tool == "Read")
        #expect(registry.markFailed("b") == nil)
        #expect(registry.markFailed("a") == nil)
    }

    @Test func knownFileContentsStayWithinTheirBudget() {
        var files = KnownFileContents(maxFileBytes: 4, maxTotalBytes: 8)
        files.set("aaaa", for: "/a")
        files.set("bbbb", for: "/b")
        _ = files.content(of: "/a")
        files.set("cccc", for: "/c")

        #expect(files.content(of: "/a") == "aaaa")
        #expect(files.content(of: "/b") == nil)
        #expect(files.content(of: "/c") == "cccc")
        files.set("ddddd", for: "/a")
        #expect(files.content(of: "/a") == nil)
        files.replace("cc", with: "x", everywhere: true, in: "/c")
        #expect(files.content(of: "/c") == "xx")
        files.replace("zz", with: "y", everywhere: false, in: "/c")
        #expect(files.content(of: "/c") == nil)
    }
    @Test func promptsAreOnlyWhatThePersonTyped() async throws {
        let long = String(repeating: "x", count: 300)
        let detail = try await readClaude([
            fixtures.claudeUser("<command-name>/model</command-name>", at: "2030-01-01T10:00:01.000Z"),
            fixtures.claudeUser("Base directory for this skill: /skills/review", at: "2030-01-01T10:00:00.000Z", meta: true),
            fixtures.claudeUser("  Fix   the\n\nsidebar  ", at: "2030-01-01T10:00:02.000Z"),
            fixtures.claudeToolUse("Bash", id: "toolu_1", input: fixtures.object(["command": "ls"]), at: "2030-01-01T10:00:03.000Z"),
            fixtures.claudeResult(for: "toolu_1", at: "2030-01-01T10:00:04.000Z"),
            fixtures.claudeUser("Explore the repo", at: "2030-01-01T10:00:05.000Z", sidechain: true),
            fixtures.claudeCompaction(at: "2030-01-01T10:00:06.000Z"),
            fixtures.claudeCompaction(at: "2030-01-01T10:00:06.500Z", sidechain: true),
            fixtures.claudeUser("This session is being continued from a previous conversation.", at: "2030-01-01T10:00:07.000Z", compactSummary: true),
            fixtures.claudeUserBlocks(["<system-reminder>Stay brief</system-reminder>", "Ship it"], at: "2030-01-01T10:00:08.000Z"),
            fixtures.claudeUser(long, at: "2030-01-01T10:00:09.000Z"),
        ])

        #expect(detail.events.map(\.kind) == [.prompt, .toolCall, .compaction, .prompt, .prompt])
        #expect(detail.events.map(\.summary) == ["Fix the sidebar", "ls", "Conversation compacted", "Ship it", String(repeating: "x", count: 200)])
        #expect(detail.events.map(\.id) == [0, 1, 2, 3, 4])
        #expect(detail.events.map(\.date) == [
            date("2030-01-01T10:00:02.000Z"),
            date("2030-01-01T10:00:03.000Z"),
            date("2030-01-01T10:00:06.000Z"),
            date("2030-01-01T10:00:08.000Z"),
            date("2030-01-01T10:00:09.000Z"),
        ])
        #expect(detail.startedAt == date("2030-01-01T10:00:00.000Z"))
        #expect(detail.endedAt == date("2030-01-01T10:00:09.000Z"))
        #expect(detail.duration == 9)
    }


    @Test func codeModeCommandsPatchesAndMcpCallsAreTheCalls() async throws {
        let diff = "--- a/repo/a.swift\n+++ b/repo/a.swift\n@@ -1,3 +1,2 @@\n-old\n--- not a header\n+new\n context"
        let detail = try await readCodex([
            fixtures.codexCustomToolCall("exec", input: #"text(await tools.exec_command({cmd: "git status"}))"#, callID: "w1", at: noon),
            fixtures.codexItem(["type": "CommandExecution", "id": "exec-1", "command": ["/bin/zsh", "-lc", "git status"], "exit_code": 1, "status": "completed"], at: noon),
            fixtures.codexItem(["type": "CommandExecution", "id": "exec-5", "command": ["python3", "-c", "print(1)"], "exit_code": 0, "status": "declined"], at: noon),
            fixtures.codexItem([
                "type": "FileChange",
                "id": "exec-2",
                "status": "completed",
                "changes": [
                    "/repo/a.swift": ["type": "update", "unified_diff": diff, "move_path": NSNull()] as [String: Any],
                    "/repo/b.md": ["type": "add", "content": "x\ny\n"],
                ] as [String: Any],
            ], at: noon),
            fixtures.codexItem(["type": "McpToolCall", "id": "exec-3", "server": "brain", "tool": "brain_search", "arguments": ["query": "cache"], "status": "failed"], at: noon),
            // Written by hand: its arguments are not in alphabetical order.
            #"{"timestamp":"\#(noon)","type":"event_msg","payload":{"type":"item_completed","item":{"type":"McpToolCall","id":"exec-4","#
                + #""server":"brain","tool":"brain_read","arguments":{"path":"notes/cache.md","context":"cmux"},"status":"completed"}}}"#,
            fixtures.codexCallOutput(for: "w1", output: "Script failed", at: noon, custom: true, success: false),
            fixtures.codexFunctionCall("spawn_agent", arguments: fixtures.object(["task_name": "review", "message": "gAAAA"]), callID: "c1", at: noon),
            fixtures.codexFunctionCall("spawn_agent", arguments: fixtures.object(["task_name": "review", "message": "gAAAA"]), callID: "c1", at: noon),
            fixtures.codexFunctionCall("js", arguments: fixtures.object(["code": "1 + 1"]), callID: "c2", at: noon),
            fixtures.codexItem(["type": "McpToolCall", "id": "c2", "server": "cua_repl", "tool": "js", "arguments": ["code": "1 + 1"], "status": "failed"], at: noon),
            fixtures.codexItem(["type": "ContextCompaction", "id": "k1"], at: noon),
        ])

        #expect(detail.events.map(\.kind) == Array(repeating: .toolCall, count: 7) + [.compaction])
        #expect(detail.events.map(\.tool) == [
            "exec_command", "exec_command", "apply_patch", "mcp__brain__brain_search", "mcp__brain__brain_read", "spawn_agent", "js", nil,
        ])
        #expect(detail.events.map(\.summary) == [
            "git status", "python3 -c print(1)", "/repo/a.swift, /repo/b.md", "cache", "notes/cache.md", "review", "1 + 1", "",
        ])
        #expect(detail.events.map(\.failed) == [true, true, false, true, false, false, true, false])
        #expect(detail.toolCalls == 7)
        #expect(detail.failedToolCalls == 4)
        #expect(detail.filesTouched == [
            SessionFileEdits(path: "/repo/a.swift", edits: 1, linesAdded: 1, linesRemoved: 2),
            SessionFileEdits(path: "/repo/b.md", edits: 1, linesAdded: 2, linesRemoved: 0),
        ])
    }


    @Test func promptsRecordedInBothFormatsCountOnce() async throws {
        let detail = try await readCodex([
            fixtures.codexLegacyUserMessage("Go", at: noon),
            fixtures.codexUserItem("Go", at: noon),
            fixtures.codexUserItem("Go", at: noon),
            fixtures.codexUserItem("Go", at: noon),
            fixtures.codexLegacyUserMessage("Stop", at: noon),
            fixtures.codexFunctionCall("exec_command", arguments: fixtures.object(["cmd": "ls"]), callID: "c1", at: noon),
            fixtures.codexUserItem("Stop", at: noon),
            fixtures.codexLegacyUserMessage("Wait", at: noon),
            fixtures.codexEvent(["type": "context_compacted"], at: noon),
            fixtures.codexUserItem("Wait", at: noon),
            fixtures.codexUserItem("<environment_context>cwd</environment_context>", at: noon),
        ])

        // The item right after the legacy "Go" is the same message; the next two are the person
        // repeating it. A tool call or a compaction in between makes a repeat a new prompt.
        #expect(detail.events.map(\.kind) == [.prompt, .prompt, .prompt, .prompt, .toolCall, .prompt, .prompt, .compaction, .prompt])
        #expect(detail.events.map(\.summary) == ["Go", "Go", "Go", "Stop", "ls", "Stop", "Wait", "", "Wait"])
    }


}
