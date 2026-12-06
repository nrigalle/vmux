/// The latest session of an agent conversation in a run: the one a later step continues.
public struct AgentSessionRecord: Sendable, Hashable {
    /// Session id, resumed by id once its terminal closed.
    public var sessionID: String
    /// The CLI that runs it.
    public var provider: SessionProvider

    /// Creates a record.
    public init(sessionID: String, provider: SessionProvider) {
        self.sessionID = sessionID
        self.provider = provider
    }
}
