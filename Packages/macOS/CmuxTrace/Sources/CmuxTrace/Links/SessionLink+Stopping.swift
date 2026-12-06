public import Foundation

extension SessionLink {
    /// Records the explicit mode used when this member was launched.
    @discardableResult
    public mutating func setRights(_ rights: SessionLinkRights?, of panelID: UUID) -> Bool {
        guard let index = members.firstIndex(where: { $0.panelID == panelID && $0.isCurrent }) else { return false }
        members[index].rights = rights
        return true
    }

}
