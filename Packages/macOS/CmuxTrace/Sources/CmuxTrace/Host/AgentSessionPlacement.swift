public import Foundation

/// Where cmux ran an agent session: its workspace and terminal, as recorded by cmux's agent hooks.
public struct AgentSessionPlacement: Sendable, Hashable {
    /// The session.
    public let session: SessionID
    /// cmux workspace that ran it.
    public let workspaceID: UUID
    /// Terminal surface (panel) that ran it.
    public let surfaceID: UUID?
    /// Transcript path reported by the agent.
    public let transcriptPath: String?
    /// Folder the agent started in.
    public let cwd: String?
    /// When the session started.
    public let startedAt: Date?
    /// Latest hook event.
    public let updatedAt: Date?

    /// Creates a placement.
    public init(
        session: SessionID,
        workspaceID: UUID,
        surfaceID: UUID?,
        transcriptPath: String?,
        cwd: String?,
        startedAt: Date?,
        updatedAt: Date?
    ) {
        self.session = session
        self.workspaceID = workspaceID
        self.surfaceID = surfaceID
        self.transcriptPath = transcriptPath
        self.cwd = cwd
        self.startedAt = startedAt
        self.updatedAt = updatedAt
    }
}
