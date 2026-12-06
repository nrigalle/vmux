public import Foundation

/// One resumable agent session as the history list shows it.
///
/// Usage includes everything the session spawned: Claude subagent transcripts and Codex child threads.
public struct SessionSummary: Identifiable, Sendable, Hashable {
    /// Provider and native id.
    public let id: SessionID
    /// Title the CLI or the user gave the session, before any rename made in this app.
    public let automaticTitle: String?
    /// First prompt the user typed, normalized to one line.
    public let firstPrompt: String?
    /// Folder the session ran in.
    public let cwd: String?
    /// Git branch of the latest activity (Claude only).
    public let gitBranch: String?
    /// Latest model.
    public let model: String?
    /// First recorded activity.
    public let startedAt: Date?
    /// Latest recorded activity, or the transcript's modification time.
    public let lastActivityAt: Date
    /// API-equivalent spend, tokens and responses, subagents included.
    public let usage: PricedUsage
    /// Prompt size of the latest main-conversation response (Claude only).
    public let contextTokens: Int?
    /// Tool calls, subagents included (Claude only).
    public let toolCalls: Int?
    /// Transcript or rollout file of the session itself.
    public let transcriptPath: String
    /// Whether some lines were too long to read, so usage may be missing.
    public let hasSkippedLines: Bool

    /// Creates a summary.
    public init(
        id: SessionID,
        automaticTitle: String?,
        firstPrompt: String?,
        cwd: String?,
        gitBranch: String?,
        model: String?,
        startedAt: Date?,
        lastActivityAt: Date,
        usage: PricedUsage,
        contextTokens: Int?,
        toolCalls: Int?,
        transcriptPath: String,
        hasSkippedLines: Bool
    ) {
        self.id = id
        self.automaticTitle = automaticTitle
        self.firstPrompt = firstPrompt
        self.cwd = cwd
        self.gitBranch = gitBranch
        self.model = model
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.usage = usage
        self.contextTokens = contextTokens
        self.toolCalls = toolCalls
        self.transcriptPath = transcriptPath
        self.hasSkippedLines = hasSkippedLines
    }
}
