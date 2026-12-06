/// The orchestrator's judgement of a session's turn.
public enum OrchestratorDecision: Sendable, Hashable {
    /// The task was accomplished; the summary is one sentence.
    case success(summary: String)
    /// The task clearly failed and retrying the same turn will not fix it.
    case failed(reason: String)
    /// The session asked a question or waits on a person.
    case needsInput(reason: String)
    /// For loop evaluators: the loop's goal is met, stop iterating.
    case loopDone(summary: String)

    /// Reply used when the judge's answer has no recognised line.
    public static let malformed = OrchestratorDecision.needsInput(reason: "Orchestrator returned a malformed response. Manual review needed.")

    /// Reads a judge reply: the first non-blank line starting with `SUCCESS:`, `FAILED:`, `NEEDS_INPUT:`
    /// or `LOOP_DONE:` (case-sensitive) wins, and the rest of that line is the summary or reason.
    /// - Parameter reply: The judge session's last answer.
    public init(parsing reply: String) {
        for rawLine in reply.javaScriptLines {
            let line = rawLine.javaScriptTrimmed
            guard !line.isEmpty else { continue }
            if let rest = Self.rest(of: line, after: "SUCCESS:") {
                self = .success(summary: rest)
                return
            }
            if let rest = Self.rest(of: line, after: "FAILED:") {
                self = .failed(reason: rest)
                return
            }
            if let rest = Self.rest(of: line, after: "NEEDS_INPUT:") {
                self = .needsInput(reason: rest)
                return
            }
            if let rest = Self.rest(of: line, after: "LOOP_DONE:") {
                self = .loopDone(summary: rest)
                return
            }
        }
        self = .malformed
    }

    /// Whether the decision lets the run move on (success or loop done).
    public var isSuccess: Bool {
        switch self {
        case .success, .loopDone: return true
        case .failed, .needsInput: return false
        }
    }

    private static func rest(of line: String, after marker: String) -> String? {
        guard line.utf16.starts(with: marker.utf16) else { return nil }
        return line.utf16Slice(from: marker.utf16Length).javaScriptTrimmed
    }
}
