import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// A team of one: a session that is its own team's CEO and hires the others. What the hub and
/// the Details page say of it must read right for one member.
@MainActor
struct HubTeamOfOneTests {
    /// A team of one member that is its CEO.
    private func solo(role: String = "Plans, hires, reports to you") -> (link: SessionLink, ceo: UUID) {
        let id = UUID()
        var link = SessionLink(workspaceID: UUID(), members: [
            SessionLinkMember(panelID: id, sessionID: nil, provider: .claude, name: "CEO", role: role),
        ], brief: "Build the billing export.", createdAt: Date())
        link.setCEO(id)
        return (link, id)
    }

    @Test func theLineUnderTheTitleCountsOneMemberInTheSingular() {
        let (link, ceo) = solo()
        #expect(LinkSummary(link: link, waits: [:]).text == "1 member")
        #expect(LinkSummary(link: link, waits: [:], activity: { $0 == ceo ? .working : nil }).text == "1 member, working")
        // Several are counted as before.
        var team = HubMockupTeam()
        team.waits = [:]
        #expect(LinkSummary(link: team.link, waits: team.waits, activity: { $0 == team.ceo ? .working : nil }).text == "5 members, 1 working")
    }

    @Test func thePencilOfATeamOfOneOffersItsOneMember() {
        let (link, ceo) = solo()
        let targets = HubWriteTargets.all(in: link)
        #expect(targets.map(\.title) == ["CEO"])
        #expect(targets.first?.conversation == SessionLinkConversation(agents: [ceo]))
    }

    @Test func theCEOsLineOfATeamOfOneReadsAsAnyLineWithOneAgent() {
        let (link, ceo) = solo()
        let line = SessionLinkConversation(agents: [ceo])
        let summary = HubHome.summary(of: line, posts: [], in: link)
        #expect(summary.title == "CEO")
        #expect(!summary.isEveryone)
        #expect(summary.audience == "CEO")
        #expect(summary.caption(waits: [:]) == .words(["Plans, hires, reports to you"]))
        #expect(summary.takesMessages)
    }

}
