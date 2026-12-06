public import Foundation

/// What an agent's hooks report in its terminal that could become a notification for the
/// person, as team rules tell them apart.
public enum SessionLinkAgentSignal: Sendable, Hashable, CaseIterable {
    /// Its turn ended, or it sits idle at its prompt.
    case turnEnded
    /// It failed: a provider error, a stop failure, an exit.
    case failed
    /// It waits in its own terminal on a question, an approval or a plan review.
    case waitingInTerminal
    /// A message the agent chose to send (a push notification of its own).
    case message
}

/// Routes member signals to the person according to the team's reporting lines.
extension SessionLink {
    /// Whether the person is notified of `signal` from the agent running in `panelID`.
    ///
    /// Decided only for a current member of a team that has not ended; any other terminal is
    /// left as plain cmux has it (true).
    /// - A turn end never notifies: the CEO writes to the person with `cmux tell @owner`,
    ///   every other member reports up the team.
    /// - A failure is told once to the member's supervisor, as a message from cmux, and
    ///   goes up the team from there. It notifies the person only for a member that reports to
    ///   them: the CEO, or a member with nobody above it. A message the agent sends is the same.
    /// - A wait in the member's terminal notifies: only the person can answer a dialog there.
    public func notifiesOwner(of signal: SessionLinkAgentSignal, fromPanel panelID: UUID) -> Bool {
        guard state != .ended, currentMember(inPanel: panelID) != nil else { return true }
        switch signal {
        case .turnEnded: return false
        case .failed, .message: return supervisor(of: panelID) == nil
        case .waitingInTerminal: return true
        }
    }
}
