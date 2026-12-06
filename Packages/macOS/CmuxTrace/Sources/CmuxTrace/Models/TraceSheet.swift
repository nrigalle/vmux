public import Foundation

/// A sheet of a Trace window.
public enum TraceSheet: Identifiable, Sendable, Hashable {
    /// Names a folder as a new workspace.
    case addWorkspace
    /// Starts sessions in a workspace.
    case newSession(NewSessionTarget)
    /// Links sessions of a workspace so they message each other.
    case linkSessions(workspaceID: UUID)
    /// Sets or clears the daily spending budget shown in the Usage menu.
    case dailyBudget

    public var id: String {
        switch self {
        case .addWorkspace: return "addWorkspace"
        case let .newSession(target): return "newSession.\(target.workspaceID.uuidString)"
        case let .linkSessions(workspaceID): return "linkSessions.\(workspaceID.uuidString)"
        case .dailyBudget: return "dailyBudget"
        }
    }
}

/// The workspace new sessions open in, captured when the sheet opens.
public struct NewSessionTarget: Sendable, Hashable {
    /// Workspace the sessions open in.
    public let workspaceID: UUID
    /// Its title, shown in the sheet.
    public let workspaceTitle: String
    /// Its folder, where the sessions start.
    public let folder: String

    /// Creates a target.
    public init(workspaceID: UUID, workspaceTitle: String, folder: String) {
        self.workspaceID = workspaceID
        self.workspaceTitle = workspaceTitle
        self.folder = folder
    }
}
