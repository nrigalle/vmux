public import Foundation

/// One row of the history list: a session with its display title and pin state resolved.
public struct HistoryRow: Identifiable, Sendable, Hashable {
    /// The session.
    public let id: SessionID
    /// Name given in the app, else the CLI's title, else the first prompt; nil when the session has none.
    public let title: String?
    /// Whether ``title`` comes from a name given in the app.
    public let hasCustomName: Bool
    /// Latest activity.
    public let lastActivityAt: Date
    /// Folder the session ran in.
    public let cwd: String?
    /// Last path component of ``cwd``.
    public let folderName: String?
    /// Latest model.
    public let model: String?
    /// API-equivalent spend, subagents included.
    public let cost: PricedCost
    /// Tokens processed and produced.
    public let tokens: Int
    /// Tool calls (Claude only).
    public let toolCalls: Int?
    /// Time between the first and the latest activity.
    public let duration: TimeInterval?
    /// Whether the session is pinned.
    public let isPinned: Bool

    /// The CLI that wrote the session.
    public var provider: SessionProvider { id.provider }

    /// First eight characters of the session id, for untitled sessions.
    public var shortID: String { String(id.nativeID.prefix(8)) }
}
