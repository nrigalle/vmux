public import Foundation

/// How one Claude transcript's responses are bucketed: local days, and replay detection.
public struct ClaudeTranscriptContext: Sendable {
    /// Responses recorded more than this long before the file was created count as replayed history.
    ///
    /// Covers skew between a record's timestamp and the file's creation; a replay copies responses
    /// that are minutes to days older.
    public static let replayTolerance: TimeInterval = 10

    /// Zone of the local days.
    public let timeZone: TimeZone
    /// Responses recorded before this instant were replayed from another transcript.
    public let replayCutoff: Date

    /// Creates a context.
    /// - Parameters:
    ///   - timeZone: Zone of the local days.
    ///   - fileCreated: Creation time of the transcript file.
    public init(timeZone: TimeZone, fileCreated: Date) {
        self.timeZone = timeZone
        replayCutoff = fileCreated.addingTimeInterval(-Self.replayTolerance)
    }

    /// Whether a response was replayed from another transcript rather than recorded in this one.
    func isReplayed(_ response: ClaudeTranscriptState.OpenResponse) -> Bool {
        response.recordedAt < replayCutoff
    }

    /// Records one response in the buckets its timestamp belongs to.
    func record(_ response: ClaudeTranscriptState.OpenResponse, own: inout ClaudeUsageBuckets, replayed: inout ClaudeUsageBuckets) {
        if isReplayed(response) {
            replayed.add(response.usage, model: response.model, at: response.recordedAt, timeZone: timeZone)
        } else {
            own.add(response.usage, model: response.model, at: response.recordedAt, timeZone: timeZone)
        }
    }
}
