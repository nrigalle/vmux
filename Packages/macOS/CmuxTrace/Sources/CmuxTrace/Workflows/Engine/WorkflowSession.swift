public import Foundation

/// A live agent session started for a workflow step.
public protocol WorkflowSession: Sendable {
    /// Session id the agent resumes it by.
    var sessionID: String { get }
    /// Transcript the agent writes.
    var transcriptPath: String { get }
    /// Waits for the next turn to end after `since`; returns promptly when the task is cancelled.
    func waitForTurnEnd(since: Date) async -> WorkflowTurnEnd
    /// Text of the latest assistant message of the current turn, empty when it wrote none.
    func lastAssistantText() async -> String
    /// Pastes `text` into the live terminal and presses Enter, starting the agent's next turn. The engine
    /// calls it only while the agent is idle between turns.
    /// - Throws: When the text could not reach the session, which the engine then resumes by id.
    func send(_ text: String) async throws
    /// Brings the session's terminal forward so a person can answer it.
    func reveal() async
    /// Ends the agent and closes its terminal; safe to call more than once.
    func dispose() async
}
