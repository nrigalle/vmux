import Foundation

/// An open session of an agent conversation.
struct LiveAgentSession {
    let session: any WorkflowSession
    /// When the turn the agent works on started; nil while it is idle between turns. Only a message that
    /// does not wait for its reply leaves an agent working after its step.
    var turnSince: Date?
}
