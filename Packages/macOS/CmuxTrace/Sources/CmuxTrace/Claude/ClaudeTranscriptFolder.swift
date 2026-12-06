import Foundation

/// Folds Claude Code transcript lines into a ``ClaudeTranscriptState``.
///
/// Byte needles pick the few line types that matter (assistant usage, the first user prompt, titles)
/// so the bulky lines (tool results, attachments, snapshots) are never decoded. Not thread-safe:
/// one folder serves one scan.
struct ClaudeTranscriptFolder: TranscriptLineFolding {
    private static let assistantNeedle = ByteNeedle(#""type":"assistant""#)
    private static let userNeedle = ByteNeedle(#""type":"user""#)
    private static let aiTitleNeedle = ByteNeedle(#""type":"ai-title""#)
    private static let customTitleNeedle = ByteNeedle(#""type":"custom-title""#)
    /// Claude Code writes one content block per line, so a line holds at most one tool call.
    private static let toolUseNeedle = ByteNeedle(#""type":"tool_use""#)
    private static let syntheticModel = "<synthetic>"

    private let context: ClaudeTranscriptContext
    /// Date used for a line whose timestamp is missing and precedes every dated line.
    private let fallbackDate: Date
    private let decoder = JSONDecoder()
    private let timestamps = TimestampParser()
    private let promptText = PromptText()

    init(context: ClaudeTranscriptContext, fallbackDate: Date) {
        self.context = context
        self.fallbackDate = fallbackDate
    }

    func initialState() -> ClaudeTranscriptState {
        ClaudeTranscriptState()
    }

    func noteSkippedLines(_ count: Int, in state: inout ClaudeTranscriptState) {
        state.oversizedLines += count
    }

    func fold(_ line: UnsafeRawBufferPointer, into state: inout ClaudeTranscriptState) {
        guard let base = line.baseAddress else { return }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)

        if Self.assistantNeedle.occurs(in: line) {
            if let record = try? decoder.decode(ClaudeUsageRecord.self, from: data), record.type == "assistant" {
                foldAssistant(record, into: &state)
                if Self.toolUseNeedle.occurs(in: line) { state.toolCalls += 1 }
            }
        } else if state.needsFirstPrompt, Self.userNeedle.occurs(in: line) {
            if let record = try? decoder.decode(ClaudePromptRecord.self, from: data), record.type == "user" {
                foldUser(record, into: &state)
            }
        } else if Self.aiTitleNeedle.occurs(in: line) || Self.customTitleNeedle.occurs(in: line) {
            if let record = try? decoder.decode(ClaudeTitleRecord.self, from: data) {
                foldTitle(record, into: &state)
            }
        }
    }

    /// Folds an assistant line's activity and usage.
    /// - Returns: The responses the line settled into the buckets, oldest first, for callers that follow each response.
    @discardableResult
    func foldAssistant(_ record: ClaudeUsageRecord, into state: inout ClaudeTranscriptState) -> [ClaudeTranscriptState.OpenResponse] {
        let date = record.timestamp.flatMap(timestamps.date(from:)) ?? state.lastActivityAt ?? fallbackDate
        state.noteLine(at: date, cwd: record.cwd, gitBranch: record.gitBranch)
        if state.lastActivityAt.map({ date > $0 }) ?? true {
            state.lastActivityAt = date
        }
        if !record.isSidechain, let model = record.model, model != Self.syntheticModel {
            state.model = model
        }
        guard let usage = record.usage else { return [] }
        if !record.isSidechain, usage.counts.promptTokens > 0 {
            state.contextTokens = usage.counts.promptTokens
        }

        let key = record.messageID.map { "\($0)|\(record.requestID ?? "")" }
        if let key, var open = state.openResponse, open.key == key {
            open.usage = open.usage.merged(with: usage)
            if let model = record.model { open.model = model }
            state.openResponse = open
            return []
        }
        var settled: [ClaudeTranscriptState.OpenResponse] = []
        if let previous = state.settleOpenResponse(using: context) { settled.append(previous) }
        let model = record.model ?? state.model ?? ""
        state.openResponse = ClaudeTranscriptState.OpenResponse(key: key, model: model, usage: usage, recordedAt: date)
        if key == nil, let unmergeable = state.settleOpenResponse(using: context) {
            settled.append(unmergeable)
        }
        return settled
    }

    private func foldUser(_ record: ClaudePromptRecord, into state: inout ClaudeTranscriptState) {
        state.noteLine(at: record.timestamp.flatMap(timestamps.date(from:)), cwd: record.cwd, gitBranch: record.gitBranch)
        guard !record.isSidechain, record.isHuman, let text = record.firstText else { return }
        state.firstPrompt = promptText.normalized(text)
    }

    private func foldTitle(_ record: ClaudeTitleRecord, into state: inout ClaudeTranscriptState) {
        switch record.type {
        case "ai-title":
            if let title = record.aiTitle { state.aiTitle = title }
        case "custom-title":
            if let title = record.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                state.customTitle = title
            }
        default:
            break
        }
    }
}
