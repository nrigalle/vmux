import Foundation

/// Reads what the session dashboard shows from a session's transcript: the timeline, tool use, file
/// edits, context and cost over time, and on demand the recorded edits of one file.
///
/// Streams each file with the index's line limits, so memory stays bounded by the newest ``maxEvents``
/// events, one chart point per response, and a capped copy of the files the session wrote or read.
/// Responses are merged, dated and priced by the index's own rules, so for a Claude session the last
/// point of the cost timeline is the index's total for it.
///
/// ```swift
/// let cards = await index.rateCards
/// let reader = SessionDetailReader(claudeRateCard: cards.claude, openAIRateCard: cards.openAI)
/// let detail = try await reader.read(summary)
/// let history = try await reader.edits(ofFile: detail.filesTouched[0].path, in: summary)
/// ```
public struct SessionDetailReader: Sendable {
    /// Newest events a detail keeps; older ones are only counted in ``SessionDetail/droppedEvents``.
    public static let maxEvents = 2_000
    /// Longest event summary, in UTF-16 units.
    static let maxSummaryLength = 200
    /// Newest edits a file history keeps; older ones are only counted in ``SessionFileHistory/droppedEdits``.
    public static let maxFileEdits = 2_000
    /// Most diff lines a file history keeps across its edits; older edits go to stay within them.
    public static let maxFileDiffLines = 200_000
    /// Most text, in UTF-8 bytes, an edit is drawn from; a larger edit keeps one too-large hunk.
    public static let maxEditTextBytes = 2 << 20

    private let claudeCalculator: ClaudeCostCalculator
    private let openAICalculator: OpenAICostCalculator
    private let reader = JSONLReader()
    private let discovery = TranscriptDiscovery()

    /// Creates a reader.
    /// - Parameters:
    ///   - claudeRateCard: Rates for Claude usage; the index's current card, so both agree.
    ///   - openAIRateCard: Rates for Codex usage; the index's current card, so both agree.
    public init(claudeRateCard: ClaudeRateCard, openAIRateCard: OpenAIRateCard) {
        claudeCalculator = ClaudeCostCalculator(rateCard: claudeRateCard)
        openAICalculator = OpenAICostCalculator(rateCard: openAIRateCard)
    }

    /// Reads the detail of a session, off the caller's actor.
    ///
    /// A Claude session also reads the subagent transcripts the index bills to it: their tool calls,
    /// failures, file edits and cost count, while the timeline and the context chart follow the
    /// session's own conversation. A Codex session reads its rollout file, the thread's latest.
    /// - Parameter summary: The session, as the index lists it.
    /// - Returns: The detail, as the files are now.
    /// - Throws: ``JSONLReader/ReadError`` when the session's transcript cannot be read, and
    ///   `CancellationError` when the task is cancelled.
    public func read(_ summary: SessionSummary) async throws -> SessionDetail {
        var detail = SessionDetailAccumulator(maxEvents: Self.maxEvents)
        try readTranscripts(of: summary, into: &detail)
        return detail.detail()
    }

    /// Reads every edit a session recorded of one file, oldest first, off the caller's actor.
    ///
    /// The transcripts are read as for ``read(_:)``, so the history holds the edits the detail counts,
    /// failed attempts included. A Claude edit shows the hunks its result records, numbered in the file;
    /// without them, the diff of the call's own texts, unnumbered. A Codex edit shows its patch's hunks,
    /// numbered when the rollout's diff headers number them.
    /// - Parameters:
    ///   - path: The file, as ``SessionFileEdits/path`` names it.
    ///   - summary: The session, as the index lists it.
    /// - Returns: The file's history, as the transcripts are now.
    /// - Throws: ``JSONLReader/ReadError`` when the session's transcript cannot be read, and
    ///   `CancellationError` when the task is cancelled.
    public func edits(ofFile path: String, in summary: SessionSummary) async throws -> SessionFileHistory {
        var detail = SessionDetailAccumulator(maxEvents: Self.maxEvents, followingFile: path)
        try readTranscripts(of: summary, into: &detail)
        return detail.fileHistory(of: path)
    }

    /// Folds every transcript of the session into `detail`.
    private func readTranscripts(of summary: SessionSummary, into detail: inout SessionDetailAccumulator) throws {
        switch summary.id.provider {
        case .claude:
            try readClaude(at: summary.transcriptPath, isSessionTranscript: true, into: &detail)
            for path in discovery.claudeSubagentFiles(ofTranscript: summary.transcriptPath) {
                do {
                    try readClaude(at: path, isSessionTranscript: false, into: &detail)
                } catch is JSONLReader.ReadError {
                    // A subagent transcript that vanished or cannot be read leaves the session readable.
                }
            }
        case .codex:
            let stamp = try stamp(of: summary.transcriptPath)
            var builder = CodexDetailBuilder(stamp: stamp, calculator: openAICalculator)
            _ = try reader.forEachLine(path: summary.transcriptPath, from: 0, to: stamp.size) { line in
                try Task.checkCancellation()
                builder.fold(line, into: &detail)
            }
        }
    }

    /// Folds one Claude transcript, the session's own or a subagent's, into `detail`.
    private func readClaude(at path: String, isSessionTranscript: Bool, into detail: inout SessionDetailAccumulator) throws {
        let stamp = try stamp(of: path)
        var builder = ClaudeDetailBuilder(stamp: stamp, isSessionTranscript: isSessionTranscript, calculator: claudeCalculator)
        _ = try reader.forEachLine(path: path, from: 0, to: stamp.size) { line in
            try Task.checkCancellation()
            builder.fold(line, into: &detail)
        }
        builder.finish(into: &detail)
    }

    /// The file's stamp, or the error reading a missing file reports.
    private func stamp(of path: String) throws -> FileStamp {
        guard let stamp = FileStamp(path: path) else {
            throw JSONLReader.ReadError(path: path, errorNumber: ENOENT)
        }
        return stamp
    }
}
