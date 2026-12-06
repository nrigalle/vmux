import CmuxTrace
import Foundation

/// The level a member works at, as the person reads a team (6 Oct 11:55 and 12:07):
/// three levels, no other. The CEO and the CTO are leads with a seat; a technical lead is kept
/// with the rank `manager`, a word nobody reads any more.
typealias HubLevel = SessionLinkRole

/// The team as the person reads it (6 Oct 12:11), on the lines the team itself keeps
/// (``SessionLink/supervisor(of:)``, ``SessionLink/level(of:)``): the CEO, then the CTO, at the
/// top side by side, each reporting to the person, then any other lead; every technical lead
/// under the CTO, whoever proposed or hired it; each worker under the member it reports to. A
/// line that cannot stand falls back as the team says (to the CEO; to the person without one),
/// so the hub never draws a line the agents are not told. Under a member, its technical leads
/// come first, each with its people, then its workers, each group in the team's order.
struct HubTeamTree {
    /// One member's place.
    struct Line: Equatable {
        let member: HubMember
        let level: HubLevel
        /// The member it stands under, nil at the top: it reports to the person.
        let parent: UUID?
        let depth: Int
    }

    /// The members in the team now, in reading order.
    let lines: [Line]

    init(link: SessionLink) {
        let members = HubMember.current(in: link)
        let byID = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        lines = link.reportingLines.compactMap { line in
            byID[line.member.panelID].map { Line(member: $0, level: link.level(of: line.member), parent: line.supervisor, depth: line.depth) }
        }
    }

    /// The level of the member in a terminal; nil for one that is not in the team now.
    func level(of panelID: UUID) -> HubLevel? {
        lines.first { $0.member.id == panelID }?.level
    }

    /// Members in reading order; the ones the tree does not hold (that left) keep their order
    /// after the others.
    func ordered(_ members: [HubMember]) -> [HubMember] {
        let places = Dictionary(lines.enumerated().map { ($0.element.member.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return members.enumerated().sorted { lhs, rhs in
            (places[lhs.element.id] ?? Int.max, lhs.offset) < (places[rhs.element.id] ?? Int.max, rhs.offset)
        }.map(\.element)
    }
}
