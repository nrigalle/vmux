public import Foundation

/// Everything learned from one Codex rollout file, folded line by line so appends stay cheap.
///
/// Usage comes from `token_count` records. Each carries the thread's running total and the latest
/// request; the difference between consecutive totals is what this file added, so repeated records,
/// counter restarts and continuation files (which start from the thread's earlier total) are each
/// counted once. When the difference is not exactly one known request, it is kept as an unsplit batch.
public struct CodexRolloutState: Sendable, Hashable, Codable {
    /// Thread id from the first `session_meta`; continuation files of a thread share it.
    public internal(set) var threadID: String?
    /// Parent thread of a spawned subagent.
    public internal(set) var parentThreadID: String?
    /// What started the thread.
    public internal(set) var source: CodexSessionSource?
    /// Client that wrote the rollout.
    public internal(set) var originator: String?
    /// Thread creation time from `session_meta`.
    public internal(set) var createdAt: Date?
    /// Folder of the latest turn, else the session's folder.
    public internal(set) var cwd: String?
    /// Model of the latest turn.
    public internal(set) var model: String?
    /// Reasoning effort of the latest turn.
    public internal(set) var effort: String?
    /// First prompt typed by the user, normalized to one line.
    public internal(set) var firstPrompt: String?
    /// Timestamp of the latest usage or user record.
    public internal(set) var lastActivityAt: Date?
    /// Usage added by this file.
    public internal(set) var usage = OpenAIUsageBuckets()
    /// Lines skipped because they were too long to read safely.
    public internal(set) var oversizedLines = 0
    /// Running total of the thread at the latest `token_count`.
    var lastTotal: OpenAITokenUsage?

    /// Folds one `token_count` record into the usage buckets.
    /// - Parameters:
    ///   - total: The thread's running total.
    ///   - last: The latest request, when the record carries it.
    ///   - date: When the record was written.
    ///   - timeZone: Zone of the local day.
    /// - Returns: The tokens the record added and their bucket, nil when it added nothing.
    @discardableResult
    mutating func recordTokenCount(
        total: OpenAITokenUsage,
        last: OpenAITokenUsage?,
        at date: Date,
        timeZone: TimeZone
    ) -> (key: OpenAIUsageBuckets.Key, tokens: OpenAITokenUsage)? {
        defer { lastTotal = total }
        noteActivity(at: date)
        guard let added = addedUsage(total: total, last: last) else { return nil }
        let key = usage.add(added.tokens, model: model ?? "", requestClass: added.requestClass, at: date, timeZone: timeZone)
        return (key, added.tokens)
    }

    /// What a record adds to the file: its request when the record is exactly one request, else the
    /// unsplit difference with the previous total.
    private func addedUsage(total: OpenAITokenUsage, last: OpenAITokenUsage?) -> (tokens: OpenAITokenUsage, requestClass: OpenAIRequestClass)? {
        guard let previous = lastTotal else {
            // First record of the file. A continuation file starts from the thread's earlier total,
            // which its first file already counted, so only the request itself is new here.
            if let last { return (last, OpenAIRequestClass(request: last)) }
            return (total, OpenAIRequestClass(batch: total))
        }
        guard let added = total.subtracting(previous) else {
            // The counter restarted: the new total covers only what followed the restart.
            if let last, last == total { return (last, OpenAIRequestClass(request: last)) }
            return (total, OpenAIRequestClass(batch: total))
        }
        guard !added.isZero else { return nil }
        if let last, last == added { return (last, OpenAIRequestClass(request: last)) }
        return (added, OpenAIRequestClass(batch: added))
    }

    /// Moves the activity time forward.
    mutating func noteActivity(at date: Date) {
        if lastActivityAt.map({ date > $0 }) ?? true {
            lastActivityAt = date
        }
    }
}
