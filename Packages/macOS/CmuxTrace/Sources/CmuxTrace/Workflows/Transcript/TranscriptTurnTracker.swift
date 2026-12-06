/// Reads new Claude transcript lines to learn when a turn ended and what the assistant said last.
///
/// A line ends a turn when it was written at or after the turn started (`ts`, else `timestamp`; a line
/// without either counts as written at 0, an unreadable timestamp is never filtered) and either its
/// `event` (else `type`) is `Stop` or its stop reason (`message.stop_reason`, else `stop_reason`) is one
/// that ends a turn. `tool_use` and `pause_turn` do not. Reading only lines not seen before keeps an old
/// turn's stop from ending a new one. The caller does the file I/O and passes complete lines.
public struct TranscriptTurnTracker: Sendable {
    /// Stop reasons after which Claude waits for the user.
    public static let turnEndingStopReasons: Set<String> = ["end_turn", "stop_sequence", "max_tokens", "refusal", "model_context_window_exceeded"]

    /// Last non-empty assistant text seen in any line so far.
    public private(set) var lastAssistantText = ""
    private let parser = JSONParser()
    private let timestamps = JavaScriptDateParser()

    /// Creates a tracker with nothing seen yet.
    public init() {}

    /// Folds new complete lines; returns whether one of them ended a turn at or after `sinceMs`.
    /// - Parameters:
    ///   - lines: Lines appended since the previous call, oldest first.
    ///   - sinceMs: When the turn being waited for started, epoch milliseconds.
    public mutating func consume(_ lines: [String], since sinceMs: Double) -> Bool {
        var turnEnded = false
        for line in lines where !line.isJavaScriptBlank {
            guard let record = (try? parser.parse(line))?.objectValue else { continue }
            if let text = assistantText(in: record), !text.isEmpty { lastAssistantText = text }
            if timestamp(of: record) < sinceMs { continue }
            let event = record["event"].flatMap { $0.isNull ? nil : $0 } ?? record["type"]
            let stopReason = record.object("message")?.string("stop_reason") ?? record.string("stop_reason")
            if event?.stringValue == "Stop" || stopReason.map(Self.turnEndingStopReasons.contains) == true {
                turnEnded = true
            }
        }
        return turnEnded
    }

    /// The assistant text a record carries: its string content, or the last `text` block of its
    /// content (top level or `message.content`), or its `text` field.
    public func assistantText(in record: JSONObject) -> String? {
        let isAssistant = record.string("type") == "assistant" || record.string("role") == "assistant" || record.string("event") == "AssistantText"
        guard isAssistant else { return nil }
        let content = record["content"].flatMap { $0.isNull ? nil : $0 } ?? record.object("message")?["content"]
        if let text = content?.stringValue { return text }
        if let blocks = content?.arrayValue {
            for block in blocks.reversed() {
                if let object = block.objectValue, object.string("type") == "text", let text = object.string("text") { return text }
            }
        }
        return record.string("text")
    }

    private func timestamp(of record: JSONObject) -> Double {
        if case let .number(value)? = record["ts"] { return value }
        if let text = record.string("timestamp") { return timestamps.milliseconds(from: text) }
        return 0
    }
}
