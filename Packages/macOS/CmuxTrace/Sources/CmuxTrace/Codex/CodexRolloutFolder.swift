import Foundation

/// Folds Codex rollout lines into a ``CodexRolloutState``.
///
/// ``CodexEnvelope`` rejects compaction snapshots, response items and world-state records before
/// any decoding. Not thread-safe: one folder serves one scan.
struct CodexRolloutFolder: TranscriptLineFolding {
    private static let tokenCountNeedle = ByteNeedle(#""type":"token_count""#)
    private static let userMessageNeedle = ByteNeedle(#""type":"user_message""#)
    private static let userItemNeedle = ByteNeedle(#""type":"UserMessage""#)

    private let timeZone: TimeZone
    /// Date used for a record without a readable timestamp and no earlier activity.
    private let fallbackDate: Date
    private let decoder = JSONDecoder()
    private let timestamps = TimestampParser()
    private let promptText = PromptText()

    init(timeZone: TimeZone, fallbackDate: Date) {
        self.timeZone = timeZone
        self.fallbackDate = fallbackDate
    }

    func initialState() -> CodexRolloutState {
        CodexRolloutState()
    }

    func noteSkippedLines(_ count: Int, in state: inout CodexRolloutState) {
        state.oversizedLines += count
    }

    func fold(_ line: UnsafeRawBufferPointer, into state: inout CodexRolloutState) {
        guard let base = line.baseAddress else { return }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)

        switch CodexEnvelope(of: line) {
        case .event:
            if Self.tokenCountNeedle.occurs(in: line) {
                foldTokenCount(data, into: &state)
            } else if state.firstPrompt == nil, Self.userItemNeedle.occurs(in: line) || Self.userMessageNeedle.occurs(in: line) {
                foldUserMessage(data, into: &state)
            }
        case .turnContext:
            guard let record = try? decoder.decode(CodexTurnContextRecord.self, from: data) else { return }
            if let model = record.model { state.model = model }
            if let cwd = record.cwd { state.cwd = cwd }
            if let effort = record.effort { state.effort = effort }
        case .sessionMeta:
            guard state.threadID == nil, let record = try? decoder.decode(CodexSessionMetaRecord.self, from: data) else { return }
            state.threadID = record.threadID
            state.parentThreadID = record.parentThreadID
            state.source = record.source
            state.originator = record.originator
            state.createdAt = record.createdAt.flatMap(timestamps.date(from:)) ?? record.timestamp.flatMap(timestamps.date(from:))
            if state.cwd == nil { state.cwd = record.cwd }
        case .responseItem, .other:
            return
        }
    }

    private func foldTokenCount(_ data: Data, into state: inout CodexRolloutState) {
        guard let record = try? decoder.decode(CodexTokenCountRecord.self, from: data), let total = record.total else { return }
        let date = record.timestamp.flatMap(timestamps.date(from:)) ?? state.lastActivityAt ?? fallbackDate
        state.recordTokenCount(total: total, last: record.last, at: date, timeZone: timeZone)
    }

    private func foldUserMessage(_ data: Data, into state: inout CodexRolloutState) {
        guard let record = try? decoder.decode(CodexUserMessageRecord.self, from: data), let text = record.text else { return }
        if let date = record.timestamp.flatMap(timestamps.date(from:)) {
            state.noteActivity(at: date)
        }
        state.firstPrompt = promptText.normalized(text)
    }
}
