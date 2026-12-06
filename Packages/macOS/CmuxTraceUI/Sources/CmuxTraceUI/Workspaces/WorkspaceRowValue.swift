import Foundation

/// Everything a workspace row draws, computed above the list so rows never read models.
struct WorkspaceRowValue: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    /// Folder of the workspace, nil when unknown.
    let directory: String?
    /// Unread notifications, shown as cmux's badge.
    let unreadCount: Int
    /// Today's API-equivalent spend, nil when the workspace spent nothing today.
    let todayCost: String?
    /// One line of state under the title.
    let statusLine: String
    /// Whether the status line asks for attention.
    let isUrgent: Bool
    let isSelected: Bool
    /// Sessions taking part in the workspace's link, 0 when it has none.
    var linkedSessions: Int = 0
    /// Whether the linked-sessions panel shows this workspace's link right now.
    var showsLinkPanel = false
}
