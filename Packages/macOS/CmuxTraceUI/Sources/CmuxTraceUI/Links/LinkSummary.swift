import CmuxTrace
import Foundation

/// What the hub says about the whole team in the line under its title: how many members it has
/// and how many of them work. Two moments keep words of their own, because nothing else on the
/// screen says them: introductions still on their way, and a team that ended.
///
/// The line never asks for attention. What needs the person (a pause, a member waiting on them)
/// is said once, in the area under the header, with its button.
enum LinkSummary: Equatable {
    case ended
    /// Counts introductions sent while others are still queued.
    case introducing(sent: Int, total: Int)
    /// The team's size, how many of its members are at work, and how many hires are on their
    /// way in. Only the members still in the team are counted; a hire that is starting is not
    /// one yet.
    case members(total: Int, working: Int, starting: Int = 0)

    /// - Parameters:
    ///   - link: The link.
    ///   - waits: Each member's state, as the app reads it from its screen; nil is idle.
    init(link: SessionLink, waits: [UUID: SessionLinkWait], activity: (UUID) -> HubMemberActivity? = { _ in nil }) {
        // The team as it is: a member that left has nothing to be introduced to any more.
        let current = Set(HubRoster.members(in: link).map(\.panelID))
        let introductions = link.log.filter { $0.kind == .introduction && current.contains($0.to) }
        let sent = introductions.filter { if case .sent = $0.state { true } else { false } }.count
        let settled = introductions.filter { !$0.isUnresolved }.count
        if link.state == .ended {
            self = .ended
        } else if settled < introductions.count {
            self = .introducing(sent: sent, total: introductions.count)
        } else {
            // A member the person holds is on hold, whatever its screen showed last.
            let current = HubRoster.members(in: link)
            let working = current.filter {
                HubRoster.isWorking($0, wait: waits[$0.panelID], activity: activity($0.panelID))
            }.count
            let starting = HubPendingHire.all(in: link).filter { $0.state == .starting }.count
            self = .members(total: current.count, working: working, starting: starting)
        }
    }

    /// The line as the person reads it: "5 members, 3 working", "5 members" when none works,
    /// then "1 hire starting" while one is on its way in.
    var text: String {
        switch self {
        case .ended:
            return String(localized: "trace.link.summaryEnded", defaultValue: "Team ended", bundle: .module)
        case let .introducing(sent, total):
            return String.localizedStringWithFormat(
                String(localized: "trace.link.summaryIntroducingSent", defaultValue: "Introducing members · %lld of %lld sent", bundle: .module), Int64(sent), Int64(total)
            )
        case let .members(total, working, starting):
            var text: String
            if total == 1 {
                // A team of one: its CEO, before it hired anybody.
                text = working > 0
                    ? String(localized: "trace.hub.oneMemberWorking", defaultValue: "1 member, working", bundle: .module)
                    : String(localized: "trace.hub.details.oneMember", defaultValue: "1 member", bundle: .module)
            } else if working > 0 {
                text = String.localizedStringWithFormat(
                    String(localized: "trace.hub.membersWorking", defaultValue: "%lld members, %lld working", bundle: .module),
                    Int64(total), Int64(working)
                )
            } else {
                text = String.localizedStringWithFormat(String(localized: "trace.hub.membersCount", defaultValue: "%lld members", bundle: .module), Int64(total))
            }
            if starting == 1 {
                text += " · " + String(localized: "trace.hub.oneHireStarting", defaultValue: "1 hire starting", bundle: .module)
            } else if starting > 1 {
                text += " · " + String.localizedStringWithFormat(String(localized: "trace.hub.hiresStarting", defaultValue: "%lld hires starting", bundle: .module), Int64(starting))
            }
            return text
        }
    }
}
