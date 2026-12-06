import Foundation

/// Folds one Codex rollout into a session detail.
///
/// Usage goes through the index's own rollout state, so `token_count` records split into requests and
/// are priced exactly as the index prices them. Tool calls are those of ``CodexToolCall``; a call made
/// twice under one id (a resumed thread records it again) counts once, and the item Codex records for a
/// call the model made itself only adds its outcome. Not thread-safe: one builder reads one file.
struct CodexDetailBuilder {
    private static let tokenCountNeedle = ByteNeedle(#""type":"token_count""#)
    private static let userMessageNeedle = ByteNeedle(#""type":"user_message""#)
    private static let userItemNeedle = ByteNeedle(#""type":"UserMessage""#)
    private static let itemNeedles = [
        ByteNeedle(#""type":"CommandExecution""#),
        ByteNeedle(#""type":"FileChange""#),
        ByteNeedle(#""type":"McpToolCall""#),
        ByteNeedle(#""type":"ContextCompaction""#),
        ByteNeedle(#""type":"context_compacted""#),
    ]
    private static let callNeedles = [ByteNeedle(#""type":"function_call""#), ByteNeedle(#""type":"custom_tool_call""#)]
    private static let outputNeedles = [ByteNeedle(#""type":"function_call_output""#), ByteNeedle(#""type":"custom_tool_call_output""#)]

    /// Date of a record without a readable timestamp and no earlier activity, as in the index.
    private let fallbackDate: Date
    private let folder: CodexRolloutFolder
    private let calculator: OpenAICostCalculator
    private let decoder = JSONDecoder()
    private let parser = JSONParser()
    private let timestamps = TimestampParser()
    private let text = PromptText(maxLength: SessionDetailReader.maxSummaryLength)
    private var rollout = CodexRolloutState()
    private var calls = ToolCallRegistry()
    /// The prompt just added to the timeline, while no other event follows it.
    private var lastPrompt: (summary: String, isItem: Bool)?

    /// Creates a builder for one file.
    /// - Parameters:
    ///   - stamp: The file's stamp; its modification time dates records that carry no time, as in the index.
    ///   - calculator: Prices each request.
    init(stamp: FileStamp, calculator: OpenAICostCalculator) {
        fallbackDate = stamp.modified
        // Prices depend on UTC days only, so the zone of the local days is irrelevant here.
        folder = CodexRolloutFolder(timeZone: .gmt, fallbackDate: stamp.modified)
        self.calculator = calculator
    }

    /// Folds one complete line.
    mutating func fold(_ line: UnsafeRawBufferPointer, into detail: inout SessionDetailAccumulator) {
        guard let base = line.baseAddress else { return }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        switch CodexEnvelope(of: line) {
        case .sessionMeta, .turnContext:
            // Their model prices the requests, and their folder resolves relative patch paths.
            folder.fold(line, into: &rollout)
        case .event:
            if Self.tokenCountNeedle.occurs(in: line) {
                foldTokenCount(data, into: &detail)
            } else if Self.userItemNeedle.occurs(in: line) || Self.userMessageNeedle.occurs(in: line) {
                foldPrompt(data, isItem: Self.userItemNeedle.occurs(in: line), into: &detail)
            } else if Self.itemNeedles.contains(where: { $0.occurs(in: line) }) {
                foldEvent(data, into: &detail)
            }
        case .responseItem:
            if Self.outputNeedles.contains(where: { $0.occurs(in: line) }) {
                foldOutput(data, into: &detail)
            } else if Self.callNeedles.contains(where: { $0.occurs(in: line) }) {
                foldCall(data, into: &detail)
            }
        case .other:
            return
        }
    }

    /// Adds the cost and context size of the requests a `token_count` record reports.
    private mutating func foldTokenCount(_ data: Data, into detail: inout SessionDetailAccumulator) {
        guard let record = try? decoder.decode(CodexTokenCountRecord.self, from: data), let total = record.total else { return }
        let stamped = record.timestamp.flatMap(timestamps.date(from:))
        detail.noteActivity(at: stamped)
        let date = stamped ?? rollout.lastActivityAt ?? fallbackDate
        guard let added = rollout.recordTokenCount(total: total, last: record.last, at: date, timeZone: .gmt) else { return }
        let key = added.key
        if let cost = calculator.cost(of: added.tokens, model: key.model, requestClass: key.requestClass, at: key.day.utcStart) {
            detail.addCost(SessionDetailPoint(date: date, value: cost.usd))
        }
        // `last` is the request that produced the record: its input is the context in use.
        if let last = record.last {
            detail.addContext(SessionDetailPoint(date: date, value: Double(last.input)))
        }
    }

    /// Adds a prompt the person typed.
    private mutating func foldPrompt(_ data: Data, isItem: Bool, into detail: inout SessionDetailAccumulator) {
        guard let record = try? decoder.decode(CodexUserMessageRecord.self, from: data) else { return }
        let date = record.timestamp.flatMap(timestamps.date(from:))
        detail.noteActivity(at: date)
        guard let summary = record.text.flatMap(text.normalized) else { return }
        // Some Codex versions record a prompt in both formats, one right after the other.
        if let previous = lastPrompt, previous.summary == summary, previous.isItem != isItem {
            lastPrompt = nil
            return
        }
        detail.appendEvent(.prompt, tool: nil, summary: summary, at: date)
        lastPrompt = (summary, isItem)
    }

    /// Adds a call the model made, unless the rollout already recorded it.
    private mutating func foldCall(_ data: Data, into detail: inout SessionDetailAccumulator) {
        guard let record = try? decoder.decode(CodexCallRecord.self, from: data), let call = CodexToolCall(call: record) else { return }
        if let id = call.id, calls.contains(id) { return }
        add(call, recordedIn: data, at: record.timestamp.flatMap(timestamps.date(from:)), into: &detail)
    }

    /// Folds a completed item or a compaction event.
    private mutating func foldEvent(_ data: Data, into detail: inout SessionDetailAccumulator) {
        guard let record = try? decoder.decode(CodexItemRecord.self, from: data) else { return }
        let date = record.timestamp.flatMap(timestamps.date(from:))
        let completed = record.eventType == "item_completed"
        if record.eventType == "context_compacted" || (completed && record.itemType == "ContextCompaction") {
            detail.noteActivity(at: date)
            lastPrompt = nil
            detail.appendEvent(.compaction, tool: nil, summary: "", at: date)
            return
        }
        guard completed, let call = CodexToolCall(item: record) else { return }
        guard let id = call.id, calls.contains(id) else {
            add(call, recordedIn: data, at: date, into: &detail)
            return
        }
        // The item of a call the model made itself: only its outcome is new.
        if call.failed, let failed = calls.markFailed(id) { detail.recordFailure(of: failed) }
    }

    /// Marks the call an output answers failed, when the output says so.
    private mutating func foldOutput(_ data: Data, into detail: inout SessionDetailAccumulator) {
        guard let record = try? decoder.decode(CodexCallOutputRecord.self, from: data), record.failed,
              let id = record.callID, let call = calls.markFailed(id)
        else { return }
        detail.recordFailure(of: call)
    }

    /// Adds a new call, read from `line`, to the timeline, the tool counts and the file edits.
    private mutating func add(_ call: CodexToolCall, recordedIn line: Data, at date: Date?, into detail: inout SessionDetailAccumulator) {
        detail.noteActivity(at: date)
        lastPrompt = nil
        // Several string arguments: only the ordered parse knows which came first.
        let subject = call.subject ?? CodexToolCall.firstStringArgument(in: (try? parser.parse(line)) ?? .null)
        let eventID = detail.appendEvent(.toolCall, tool: call.name, summary: text.oneLine(subject), at: date)
        detail.recordCall(of: call.name)
        // A patch holds one change per file, so at most one of them is the file a history follows.
        var historyEntry: Int?
        for change in call.changes {
            let entry = detail.recordEdit(
                .patch(change),
                of: absolutePath(change.path),
                added: change.added,
                removed: change.removed,
                date: date,
                tool: call.name,
                provenance: nil,
                awaitsResult: false
            )
            historyEntry = historyEntry ?? entry
        }
        guard let id = call.id else { return }
        calls.register(id, tool: call.name, eventID: eventID, historyEntry: historyEntry)
        if call.failed, let failed = calls.markFailed(id) { detail.recordFailure(of: failed) }
    }

    /// `path` resolved against the turn's folder when relative, as `apply_patch` resolves it.
    private func absolutePath(_ path: String) -> String {
        guard !path.hasPrefix("/"), let cwd = rollout.cwd else { return path }
        return URL(fileURLWithPath: cwd, isDirectory: true).appendingPathComponent(path).standardizedFileURL.path
    }
}
