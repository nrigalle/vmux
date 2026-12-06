public import Foundation

/// Everything learned from one Claude Code transcript, folded line by line so appends stay cheap.
///
/// Claude Code writes one line per content block and repeats the response's usage on each, so the
/// latest response stays open (merged) until a line of another response arrives. Responses
/// recorded before the file existed were replayed from another transcript by a resumed or forked session;
/// they land in ``replayed`` and only count when the file has no usage of its own (a copied transcript).
public struct ClaudeTranscriptState: Sendable, Hashable, Codable {
    /// A response whose later lines may still raise its output count.
    struct OpenResponse: Sendable, Hashable, Codable {
        /// `message.id` joined with `requestId`, or nil for lines that cannot be merged.
        let key: String?
        var model: String
        var usage: ClaudeTokenUsage
        let recordedAt: Date
    }

    /// Settled usage recorded after the file was created.
    var own = ClaudeUsageBuckets()
    /// Settled usage recorded before the file was created.
    var replayed = ClaudeUsageBuckets()
    var openResponse: OpenResponse?
    /// First prompt typed by the user, normalized to one line.
    public internal(set) var firstPrompt: String?
    /// Latest title Claude generated for the session.
    public internal(set) var aiTitle: String?
    /// Latest title the user set with `/rename`.
    public internal(set) var customTitle: String?
    /// Working directory of the first line that names one.
    public internal(set) var cwd: String?
    /// Git branch of the latest line that names one.
    public internal(set) var gitBranch: String?
    /// Latest model of the main conversation.
    public internal(set) var model: String?
    /// Timestamp of the first user or assistant line.
    public internal(set) var startedAt: Date?
    /// Timestamp of the latest assistant line.
    public internal(set) var lastActivityAt: Date?
    /// Prompt size of the latest main-conversation response: the context window in use.
    public internal(set) var contextTokens: Int?
    /// Tool calls made in the main conversation and its sidechains.
    public internal(set) var toolCalls = 0
    /// Lines skipped because they were too long to read safely; usage may be missing when non-zero.
    public internal(set) var oversizedLines = 0

    /// Whether user lines still need decoding to find the first prompt.
    var needsFirstPrompt: Bool { firstPrompt == nil }

    /// Records activity metadata shared by user and assistant lines.
    mutating func noteLine(at date: Date?, cwd lineCwd: String?, gitBranch lineBranch: String?) {
        if let date {
            if startedAt == nil { startedAt = date }
        }
        if cwd == nil, let lineCwd { cwd = lineCwd }
        if let lineBranch { gitBranch = lineBranch }
    }
}
