import Foundation

/// Folds one Claude Code transcript, the session's own or one of its subagents', into a session detail.
///
/// Usage goes through the index's own folder, so streamed lines merge into responses, and history
/// replayed from another transcript is set apart, exactly as the index bills them. Every line's tool
/// calls, failures and file edits count; prompts, compactions, timeline events and the context chart
/// follow the main conversation of the session's own transcript. A file edit is counted from the call's
/// texts, then from the structured patch its result records, which is the exact change.
/// Not thread-safe: one builder reads one file.
struct ClaudeDetailBuilder {
    /// The responses of one kind of history; the file keeps one kind once it is read whole.
    private struct Responses {
        var count = 0
        var costs: [SessionDetailPoint] = []
        var contexts: [SessionDetailPoint] = []

        /// Counts a response and keeps its chart points.
        mutating func add(cost: Double?, contextTokens: Int?, at date: Date) {
            count += 1
            if let cost { costs.append(SessionDetailPoint(date: date, value: cost)) }
            if let contextTokens { contexts.append(SessionDetailPoint(date: date, value: Double(contextTokens))) }
        }
    }

    private static let assistantNeedle = ByteNeedle(#""type":"assistant""#)
    private static let userNeedle = ByteNeedle(#""type":"user""#)
    private static let toolUseNeedle = ByteNeedle(#""type":"tool_use""#)
    private static let compactionNeedle = ByteNeedle(#""subtype":"compact_boundary""#)
    private static let structuredPatchNeedle = ByteNeedle(#""structuredPatch""#)

    private let isSessionTranscript: Bool
    private let context: ClaudeTranscriptContext
    private let folder: ClaudeTranscriptFolder
    private let calculator: ClaudeCostCalculator
    private let decoder = JSONDecoder()
    private let parser = JSONParser()
    private let timestamps = TimestampParser()
    private let text = PromptText(maxLength: SessionDetailReader.maxSummaryLength)
    private let differ = LineDiffer()
    private var usage = ClaudeTranscriptState()
    /// Whether the open response came from a sidechain; all lines of one response share it.
    private var openResponseIsSidechain = false
    private var own = Responses()
    private var replayed = Responses()
    private var calls = ToolCallRegistry()
    private var knownFiles = KnownFileContents()

    /// Creates a builder for one file.
    /// - Parameters:
    ///   - stamp: The file's stamp; its creation time tells replayed history apart, as in the index.
    ///   - isSessionTranscript: Whether the file is the session's own transcript rather than a subagent's.
    ///   - calculator: Prices each response.
    init(stamp: FileStamp, isSessionTranscript: Bool, calculator: ClaudeCostCalculator) {
        // Prices depend on UTC days only, so the zone of the local days is irrelevant here.
        context = ClaudeTranscriptContext(timeZone: .gmt, fileCreated: stamp.created)
        folder = ClaudeTranscriptFolder(context: context, fallbackDate: stamp.modified)
        self.isSessionTranscript = isSessionTranscript
        self.calculator = calculator
    }

    /// Folds one complete line.
    mutating func fold(_ line: UnsafeRawBufferPointer, into detail: inout SessionDetailAccumulator) {
        guard let base = line.baseAddress else { return }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        if Self.assistantNeedle.occurs(in: line),
           let record = try? decoder.decode(ClaudeUsageRecord.self, from: data), record.type == "assistant" {
            foldAssistant(record, line: data, hasToolUse: Self.toolUseNeedle.occurs(in: line), into: &detail)
        } else if Self.userNeedle.occurs(in: line) || Self.compactionNeedle.occurs(in: line),
                  let record = try? decoder.decode(ClaudeTimelineRecord.self, from: data) {
            foldTimeline(record, line: data, recordsPatch: Self.structuredPatchNeedle.occurs(in: line), into: &detail)
        }
    }

    /// Settles the response still open, hands the file's chart points over, and draws the edits no
    /// result settled.
    mutating func finish(into detail: inout SessionDetailAccumulator) {
        if let open = usage.settleOpenResponse(using: context) {
            settle(open, isSidechain: openResponseIsSidechain)
        }
        detail.settleEdits()
        // As the index bills it: replayed history counts only in a file with no response of its own.
        let kept = own.count > 0 ? own : replayed
        for point in kept.costs { detail.addCost(point) }
        for point in kept.contexts { detail.addContext(point) }
    }

    /// Settles the responses the line ends, then counts the tools it calls.
    private mutating func foldAssistant(
        _ record: ClaudeUsageRecord,
        line: Data,
        hasToolUse: Bool,
        into detail: inout SessionDetailAccumulator
    ) {
        let date = record.timestamp.flatMap(timestamps.date(from:))
        detail.noteActivity(at: date)
        for response in folder.foldAssistant(record, into: &usage) {
            // A response without a key settles with its own line; any other is the one open before it.
            settle(response, isSidechain: response.key == nil ? record.isSidechain : openResponseIsSidechain)
        }
        if usage.openResponse != nil { openResponseIsSidechain = record.isSidechain }

        guard hasToolUse, let toolCalls = try? decoder.decode(ClaudeToolUseRecord.self, from: line) else { return }
        for toolUse in toolCalls.toolUses {
            // Several string inputs and no named subject: only the ordered parse knows which came first.
            let subject = toolUse.subject
                ?? ClaudeToolUse.firstStringInput(ofCall: toolUse.id, in: (try? parser.parse(line)) ?? .null)
            foldToolUse(
                toolUse,
                subject: subject,
                at: date,
                onTimeline: isSessionTranscript && !record.isSidechain,
                agent: toolCalls.agent,
                into: &detail
            )
        }
    }

    /// Prices a response and files its chart points under own or replayed history.
    private mutating func settle(_ response: ClaudeTranscriptState.OpenResponse, isSidechain: Bool) {
        let day = UsageDay(containing: response.recordedAt, in: context.timeZone)
        let cost = calculator.cost(
            of: response.usage.counts,
            model: response.model,
            billing: ClaudeBillingClass(response.usage),
            at: day.utcStart
        )
        let promptTokens = response.usage.counts.promptTokens
        let contextTokens = isSessionTranscript && !isSidechain && promptTokens > 0 ? promptTokens : nil
        if context.isReplayed(response) {
            replayed.add(cost: cost, contextTokens: contextTokens, at: response.recordedAt)
        } else {
            own.add(cost: cost, contextTokens: contextTokens, at: response.recordedAt)
        }
    }

    /// Counts a tool call, puts it on the timeline when it belongs there, and records the file edit it asks for.
    private mutating func foldToolUse(
        _ toolUse: ClaudeToolUse,
        subject: String,
        at date: Date?,
        onTimeline: Bool,
        agent: String?,
        into detail: inout SessionDetailAccumulator
    ) {
        let eventID = onTimeline
            ? detail.appendEvent(.toolCall, tool: toolUse.name, summary: text.oneLine(subject), at: date)
            : nil
        detail.recordCall(of: toolUse.name)
        var historyEntry: Int?
        var pendingEdit: ToolCallRegistry.PendingEdit?
        if let edit = toolUse.fileEdit {
            let (path, content) = fileContent(of: edit)
            let counts = content.lineCounts(using: differ)
            historyEntry = detail.recordEdit(
                content,
                of: path,
                added: counts.added,
                removed: counts.removed,
                date: date,
                tool: toolUse.name,
                provenance: agent,
                awaitsResult: true
            )
            pendingEdit = ToolCallRegistry.PendingEdit(path: path, added: counts.added, removed: counts.removed)
        }
        if let id = toolUse.id {
            calls.register(id, tool: toolUse.name, eventID: eventID, historyEntry: historyEntry, pendingEdit: pendingEdit)
        }
    }

    /// The file an edit changes and its texts, keeping the known text of that file current.
    private mutating func fileContent(of edit: ClaudeToolUse.FileEdit) -> (path: String, content: FileEditContent) {
        switch edit {
        case let .write(path, text):
            // A write replaces the whole file: it is diffed against the text this transcript last showed.
            let content = FileEditContent.write(before: knownFiles.content(of: path), after: text)
            knownFiles.set(text, for: path)
            return (path, content)
        case let .replace(path, replacements):
            for replacement in replacements {
                knownFiles.replace(replacement.old, with: replacement.new, everywhere: replacement.everywhere, in: path)
            }
            return (path, .replacements(replacements))
        case let .notebook(path, oldSource, newSource):
            return (path, .notebook(oldSource: oldSource, newSource: newSource))
        }
    }

    /// Folds a user line (a prompt, tool results, a whole-file read) or a compaction marker.
    private mutating func foldTimeline(
        _ record: ClaudeTimelineRecord,
        line: Data,
        recordsPatch: Bool,
        into detail: inout SessionDetailAccumulator
    ) {
        let date = record.timestamp.flatMap(timestamps.date(from:))
        switch record.type {
        case "user":
            detail.noteActivity(at: date)
            for result in record.toolResults {
                if result.isError, let call = calls.markFailed(result.toolUseID) { detail.recordFailure(of: call) }
                // Claude Code writes each result on a line of its own, with that call's `toolUseResult`.
                let owned = recordsPatch && record.toolResults.count == 1
                settleEdit(answeredBy: result, patch: owned ? line : nil, into: &detail)
            }
            if let file = record.fileRead { knownFiles.set(file.content, for: file.path) }
            guard isSessionTranscript, !record.isSidechain, !record.isMeta, !record.isCompactSummary else { return }
            let typed = record.texts.filter { !text.isInjected($0) }.joined(separator: " ")
            if let prompt = text.normalized(typed) {
                detail.appendEvent(.prompt, tool: nil, summary: prompt, at: date)
            }
        case "system" where record.subtype == "compact_boundary":
            detail.noteActivity(at: date)
            guard isSessionTranscript, !record.isSidechain else { return }
            detail.appendEvent(.compaction, tool: nil, summary: text.oneLine(record.systemText ?? ""), at: date)
        default:
            return
        }
    }

    /// Settles the file edit a result answers: the structured patch in `patch`, the result's line when it
    /// owns one, replaces the counts and hunks drawn from the call's texts.
    private mutating func settleEdit(
        answeredBy result: ClaudeTimelineRecord.ToolResult,
        patch line: Data?,
        into detail: inout SessionDetailAccumulator
    ) {
        guard let call = calls.call(result.toolUseID), call.pendingEdit != nil || call.historyEntry != nil else { return }
        let patch = line.flatMap { try? decoder.decode(ClaudeStructuredPatchRecord.self, from: $0) }
        let exact = patch.flatMap { $0.hunks.isEmpty ? nil : $0 }
        if let edit = calls.takePendingEdit(result.toolUseID), let exact {
            detail.reviseEdit(of: edit.path, from: (edit.added, edit.removed), to: exact.lineCounts)
        }
        if let entry = call.historyEntry { detail.settleEdit(entry, with: exact) }
    }
}
