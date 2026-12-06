public import Foundation

/// The team's leads as the leads' column sees them (item 39 layout; turn 68 review).
extension SessionLink {
    /// Every technical lead on the team, parked or not: the panels whose rows the leads'
    /// column holds or just held, so a closed row is evened against the right ones. Read from
    /// the team, it survives a relaunch and follows a member moved to a new pane.
    public var leadPanels: Set<UUID> {
        Set(currentMembers.filter { $0.rank == .technicalLead }.map(\.panelID))
    }

    /// The technical leads that hold a row now: a parked (let go) lead holds none, so it is
    /// never the anchor the next lead stacks under. A lead on its way back counts again.
    public var activeLeadPanels: Set<UUID> {
        Set(currentMembers.filter { $0.rank == .technicalLead && ($0.parking == nil || $0.parking?.failedDuring == .lettingGo) }.map(\.panelID))
    }
}

