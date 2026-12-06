import CmuxTrace
import Foundation

/// Shared count projection; parked records remain available to history and recovery views.
enum HubRoster {
    /// Counts each current, unparked terminal once, without counting hires still starting.
    static func members(in link: SessionLink) -> [SessionLinkMember] {
        var seen = Set<UUID>()
        return link.currentMembers.filter { $0.parking == nil && seen.insert($0.panelID).inserted }
    }

    /// Uses the same availability precedence as a member's detail row.
    static func isWorking(_ member: SessionLinkMember, wait: SessionLinkWait?, activity: HubMemberActivity?) -> Bool {
        member.isCurrent && member.parking == nil && wait == nil && activity == .working
    }

    /// Counts linked terminals once across teams; historical parking records do not add agents.
    static func count(in links: [SessionLink]) -> Int {
        Set(links.flatMap { members(in: $0).map(\.panelID) }).count
    }
}
