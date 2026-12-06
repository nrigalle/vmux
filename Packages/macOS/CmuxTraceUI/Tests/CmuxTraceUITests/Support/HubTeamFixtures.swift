import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

// The one test file that makes what hiring adds to a team: hires, members that left, the
// events these leave, hires that are still starting, a member's level. It goes through the
// team's own calls (`completeHire`, `dismiss`, `setRank`), so a fixture the team refuses says so in the test that asked for it. A hire is
// written down as the team writes an accepted one, then completed by the team: these teams are
// the ones built before the rules of 6 Oct 12:07 (only the seats and the technical leads allowed
// to hire), which the hub must still draw as they are.

extension HubMockupTeam {
    /// The mock-up's team as its conversation tells it: the person linked the CEO, Backend and
    /// Frontend, Backend hired Tests at 13:58, and the CEO hired Review a minute later. The
    /// five keep the colors the mock-up gives them, in that order.
    static func withHires() -> HubMockupTeam {
        var team = HubMockupTeam(linked: 3)
        team.hire("Tests", role: "Writes and runs the tests", panelID: team.tests, by: team.backend, at: team.time(13, 58))
        team.hire("Review", role: "Reviews before merge", panelID: team.review, by: team.ceo, at: team.time(13, 59), provider: .codex, model: "gpt-6.1-sol", effort: "medium")
        return team
    }

    /// A member hires another, written as a file of that time holds it: the member with its
    /// request, its introduction (received, so the team is past introducing) and the "hired"
    /// event. Since turn 68 the team hires only into an agreed place, which these teams, built
    /// before staffing, never had; the hub must still draw them.
    /// - Returns: The hire's terminal.
    @discardableResult
    mutating func hire(
        _ name: String, as rank: SessionLinkRole = .worker, role: String = "", panelID: UUID = UUID(), by hirer: UUID, at date: Date,
        provider: SessionProvider = .claude, model: String = "claude-opus-5-5", effort: String = "high"
    ) -> UUID {
        change { link in
            guard link.member(inPanel: panelID) == nil else {
                Issue.record("The terminal of \(name) already holds a member")
                return
            }
            link.members.append(SessionLinkMember(
                panelID: panelID, sessionID: nil, provider: provider, name: name, role: role, supervisor: hirer, rank: rank,
                colorIndex: HubTeamFixtures.nextColorIndex(in: link), hiredAt: date, model: model, effort: effort, hireRequestID: UUID().uuidString
            ))
            link.log.append(SessionLinkMessage(
                id: UUID().uuidString, kind: .introduction, from: nil, to: panelID, text: "Introduction of \(name).", createdAt: date, state: .sent(at: date)
            ))
            let hirerName = link.member(inPanel: hirer)?.name ?? "A member"
            link.log.append(SessionLinkMessage(
                id: UUID().uuidString, kind: .event, from: nil, to: SessionLink.ownerID, text: "\(hirerName) hired \(name)", createdAt: date,
                state: .sent(at: date), event: .hired(member: panelID, by: hirer)
            ))
        }
        return panelID
    }

    /// A member leaves: removed by the person with nil, or dismissed by another member as an
    /// earlier build let members do (only the person removes now; agents let go): the team's
    /// history then names that member, as a file of that time holds it.
    mutating func dismiss(_ panelID: UUID, by actor: UUID?, at date: Date) {
        change { link in
            do {
                try link.dismiss(panelID, by: .owner, now: date, makeID: { UUID().uuidString })
            } catch {
                Issue.record("The team refused the dismissal: \(error)")
            }
            guard let actor, let index = link.log.lastIndex(where: { $0.event == .dismissed(member: panelID, by: nil) }) else { return }
            let old = link.log[index]
            link.log[index] = SessionLinkMessage(
                id: old.id, kind: old.kind, from: old.from, to: old.to, text: old.text, createdAt: old.createdAt, state: old.state,
                event: .dismissed(member: panelID, by: actor)
            )
        }
    }

    /// A hire that is written down and not a member yet: starting, or failed with a reason.
    /// - Returns: The request's id.
    @discardableResult
    mutating func pendingHire(
        _ name: String, as rank: SessionLinkRole = .worker, role: String = "", by hirer: UUID, at date: Date, failed reason: String? = nil,
        provider: SessionProvider = .claude, model: String = "claude-opus-5-5", effort: String = "high"
    ) -> String {
        let requestID = UUID().uuidString
        change { link in
            HubTeamFixtures.addPendingHire(
                name, as: rank, role: role, requestID: requestID, by: hirer, at: date, failed: reason, provider: provider, model: model, effort: effort, to: &link
            )
        }
        return requestID
    }

    /// Gives a member a color of the test's choice, as if the team had given it that one.
    mutating func setColor(_ index: Int, of panelID: UUID) {
        change { link in
            guard let place = link.members.firstIndex(where: { $0.panelID == panelID }) else { return }
            link.members[place].colorIndex = index
        }
    }
}

/// What the fixtures above share with teams built another way.
enum HubTeamFixtures {
    /// The models the fixtures' Mac can start: the ones the person's table names.
    static let installedModels: Set<String> = ["claude-opus-5-5", "gpt-6.1-sol", "gpt-6-astra"]

    /// The color the team gives its next hire, as it chooses it: the one fewest members have
    /// now, then the one fewest ever had, then the first.
    static func nextColorIndex(in link: SessionLink) -> Int {
        let count = SessionLink.memberColorCount
        var current = [Int](repeating: 0, count: count)
        var ever = current
        func slot(_ index: Int) -> Int { ((index % count) + count) % count }
        for member in link.members {
            ever[slot(member.colorIndex)] += 1
            if member.isCurrent { current[slot(member.colorIndex)] += 1 }
        }
        for pending in link.pendingHires where !pending.isFailed {
            ever[slot(pending.colorIndex)] += 1
            current[slot(pending.colorIndex)] += 1
        }
        return (0..<count).min { (current[$0], ever[$0], $0) < (current[$1], ever[$1], $1) } ?? 0
    }

    /// Writes a hire down in a team as one that is not a member yet: starting, or failed with a
    /// reason. Straight into the team's list, as a file read at launch would hold it, with the
    /// color the team would keep for it.
    static func addPendingHire(
        _ name: String, as rank: SessionLinkRole = .worker, role: String = "", requestID: String, by hirer: UUID, at date: Date = Date(),
        failed reason: String? = nil, provider: SessionProvider = .claude, model: String = "claude-opus-5-5", effort: String = "high",
        to link: inout SessionLink
    ) {
        let hire = SessionLinkHire(name: name, rank: rank, provider: provider, model: model, effort: effort, role: role)
        let taken = link.members.map(\.colorIndex) + link.pendingHires.map(\.colorIndex)
        link.pendingHires.append(SessionLinkPendingHire(
            requestID: requestID, hire: hire, hirer: hirer, scheduledAt: date, state: reason.map { .failed(reason: $0) } ?? .starting,
            colorIndex: (taken.max() ?? -1) + 1
        ))
    }

    /// A team of `count` members the person linked, named "Member 1" and on, for what a team
    /// of ten or twelve looks like.
    static func team(of count: Int, createdAt: Date = Date()) -> SessionLink {
        SessionLink(workspaceID: UUID(), members: (0..<count).map { place in
            SessionLinkMember(panelID: UUID(), sessionID: nil, provider: place.isMultiple(of: 2) ? .claude : .codex, name: "Member \(place + 1)", role: "")
        }, brief: "", createdAt: createdAt)
    }
}
