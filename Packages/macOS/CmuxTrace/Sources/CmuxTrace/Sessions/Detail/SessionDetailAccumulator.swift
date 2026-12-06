import Foundation

/// What the builders read from a session's files, assembled into a ``SessionDetail`` once all are read.
///
/// Builders report events, calls, failures, edits and priced responses as they meet them; counts are
/// kept per tool and per file, and sorting and summing happen once, in ``detail()``. When it follows a
/// file, the edits of that file are also kept whole, for ``fileHistory(of:)``.
struct SessionDetailAccumulator {
    private struct ToolTotals {
        var calls = 0
        var failures = 0
    }

    private struct FileTotals {
        var edits = 0
        var added = 0
        var removed = 0
    }

    private var events: SessionEventLog
    private var tools: [String: ToolTotals] = [:]
    private var files: [String: FileTotals] = [:]
    private var contextTimeline: [SessionDetailPoint] = []
    /// Cost of each priced response, not yet cumulative: files are read one after another, so the
    /// responses of a session and its subagents are put in time order only at the end.
    private var responseCosts: [SessionDetailPoint] = []
    private var startedAt: Date?
    private var endedAt: Date?
    private let memoryFiles = MemoryFileMatcher()
    private var history: FileHistoryAccumulator?

    /// Creates an empty accumulator.
    /// - Parameters:
    ///   - maxEvents: Newest timeline events kept.
    ///   - path: The file whose edits are kept whole, nil for none.
    init(maxEvents: Int, followingFile path: String? = nil) {
        events = SessionEventLog(capacity: maxEvents)
        history = path.map(FileHistoryAccumulator.init(path:))
    }

    /// Widens the session's span to include `date`.
    mutating func noteActivity(at date: Date?) {
        guard let date else { return }
        if startedAt.map({ date < $0 }) ?? true { startedAt = date }
        if endedAt.map({ date > $0 }) ?? true { endedAt = date }
    }

    /// Adds a timeline event.
    /// - Returns: The event's id.
    @discardableResult
    mutating func appendEvent(_ kind: SessionDetailEvent.Kind, tool: String?, summary: String, at date: Date?) -> Int {
        events.append(kind, tool: tool, summary: summary, at: date)
    }

    /// Counts one call of `tool`.
    mutating func recordCall(of tool: String) {
        tools[tool, default: ToolTotals()].calls += 1
    }

    /// Counts a failed call, and flags its timeline event and its edit of the file followed.
    mutating func recordFailure(of call: ToolCallRegistry.Call) {
        tools[call.tool, default: ToolTotals()].failures += 1
        if let eventID = call.eventID { events.markFailed(eventID) }
        if let entry = call.historyEntry { history?.markFailed(entry) }
    }

    /// Counts one edit of the file at `path`, and keeps it whole when that is the file followed.
    /// - Parameters:
    ///   - content: The call's texts.
    ///   - path: The edited file.
    ///   - added: Lines the texts add.
    ///   - removed: Lines the texts remove.
    ///   - date: When the call was made.
    ///   - tool: The tool called.
    ///   - provenance: The agent the transcript attributes the call to.
    ///   - awaitsResult: Whether a later result may record the exact change.
    /// - Returns: The edit's handle in the file history, nil when another file is followed or none.
    mutating func recordEdit(
        _ content: FileEditContent,
        of path: String,
        added: Int,
        removed: Int,
        date: Date?,
        tool: String,
        provenance: String?,
        awaitsResult: Bool
    ) -> Int? {
        var totals = files[path] ?? FileTotals()
        totals.edits += 1
        totals.added += added
        totals.removed += removed
        files[path] = totals
        guard history?.path == path else { return nil }
        return history?.append(content, added: added, removed: removed, date: date, tool: tool, provenance: provenance, awaitsResult: awaitsResult)
    }

    /// Replaces the lines an edit of `path` was counted with by those its result records.
    mutating func reviseEdit(of path: String, from counted: (added: Int, removed: Int), to recorded: (added: Int, removed: Int)) {
        files[path]?.added += recorded.added - counted.added
        files[path]?.removed += recorded.removed - counted.removed
    }

    /// Draws an edit of the file followed, from `patch` when its result records one.
    mutating func settleEdit(_ entry: Int, with patch: ClaudeStructuredPatchRecord?) {
        history?.settle(entry, with: patch)
    }

    /// Draws the edits of the file followed that no result settled.
    mutating func settleEdits() {
        history?.settleAll()
    }

    /// Adds the prompt size of a response; points arrive in time order.
    mutating func addContext(_ point: SessionDetailPoint) {
        contextTimeline.append(point)
    }

    /// Adds the cost of one priced response, in US dollars.
    mutating func addCost(_ point: SessionDetailPoint) {
        responseCosts.append(point)
    }

    /// The recorded edits of `path`, oldest first; none when the accumulator follows another file.
    func fileHistory(of path: String) -> SessionFileHistory {
        guard let history, history.path == path else { return SessionFileHistory(path: path, edits: [], droppedEdits: 0) }
        return history.history()
    }

    /// The assembled detail: tools by calls, files by lines changed, costs summed in time order.
    func detail() -> SessionDetail {
        // Equal dates keep reading order, so the timeline is the same on every read.
        let ordered = responseCosts.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }
        var costTimeline: [SessionDetailPoint] = []
        costTimeline.reserveCapacity(ordered.count)
        var total = 0.0
        for (_, point) in ordered {
            total += point.value
            costTimeline.append(SessionDetailPoint(date: point.date, value: total))
        }

        let toolStats = tools
            .map { SessionToolStat(name: $0.key, calls: $0.value.calls, failures: $0.value.failures) }
            .sorted { $0.calls != $1.calls ? $0.calls > $1.calls : $0.name < $1.name }
        let edited = files
            .map { SessionFileEdits(path: $0.key, edits: $0.value.edits, linesAdded: $0.value.added, linesRemoved: $0.value.removed) }
            .sorted { lhs, rhs in
                let lhsLines = lhs.linesAdded + lhs.linesRemoved
                let rhsLines = rhs.linesAdded + rhs.linesRemoved
                return lhsLines != rhsLines ? lhsLines > rhsLines : lhs.path < rhs.path
            }

        return SessionDetail(
            startedAt: startedAt,
            endedAt: endedAt,
            toolCalls: toolStats.reduce(0) { $0 + $1.calls },
            failedToolCalls: toolStats.reduce(0) { $0 + $1.failures },
            linesAdded: edited.reduce(0) { $0 + $1.linesAdded },
            linesRemoved: edited.reduce(0) { $0 + $1.linesRemoved },
            contextTimeline: contextTimeline,
            costTimeline: costTimeline,
            toolStats: toolStats,
            events: events.events,
            droppedEvents: events.dropped,
            filesTouched: edited.filter { !memoryFiles.matches($0.path) },
            memoryEdits: edited.filter { memoryFiles.matches($0.path) }
        )
    }
}
