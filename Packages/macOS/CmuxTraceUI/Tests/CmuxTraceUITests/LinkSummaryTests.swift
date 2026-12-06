import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

@Suite("Team summary line")
struct LinkSummaryTests {
    private let lead = UUID()
    private let engineer = UUID()
    private let start = Date(timeIntervalSince1970: 1_900_000_000)

    private func link() -> SessionLink {
        SessionLink(workspaceID: UUID(), members: [
            SessionLinkMember(panelID: lead, sessionID: nil, provider: .codex, name: "Lead", role: ""),
            SessionLinkMember(panelID: engineer, sessionID: nil, provider: .claude, name: "Engineer", role: ""),
        ], brief: "", createdAt: start)
    }

    private func message(_ id: String, from: UUID?, to: UUID, after seconds: TimeInterval, kind: SessionLinkMessage.Kind = .message) -> SessionLinkMessage {
        SessionLinkMessage(id: id, kind: kind, from: from, to: to, text: id, createdAt: start.addingTimeInterval(seconds))
    }


    @Test func onlyTheIntroductionsOfTheMembersStillInTheTeamAreCounted() {
        var link = link()
        // Two members came and left, one before its introduction went in.
        let gone = UUID()
        let goneEarlier = UUID()
        link.members.append(SessionLinkMember(panelID: gone, sessionID: nil, provider: .codex, name: "Gone", role: ""))
        link.members.append(SessionLinkMember(panelID: goneEarlier, sessionID: nil, provider: .claude, name: "Earlier", role: ""))
        link.log = [
            message("i1", from: nil, to: lead, after: 0, kind: .introduction),
            message("i2", from: nil, to: engineer, after: 0, kind: .introduction),
            message("i3", from: nil, to: gone, after: 1, kind: .introduction),
            message("i4", from: nil, to: goneEarlier, after: 1, kind: .introduction),
        ]
        for id in ["i1", "i2", "i4"] {
            link.markSent(id, at: start)
        }
        let index = link.members.firstIndex { $0.panelID == gone }!
        link.members[index].leftAt = start.addingTimeInterval(2)
        let earlier = link.members.firstIndex { $0.panelID == goneEarlier }!
        link.members[earlier].leftAt = start.addingTimeInterval(2)
        // Its introduction never arriving says nothing about the team as it is: two members,
        // both told.
        #expect(LinkSummary(link: link, waits: [:]) == .members(total: 2, working: 0))
        // And the count of a team still introducing its members is of its members.
        link.log.append(message("i5", from: nil, to: lead, after: 3, kind: .introduction))
        #expect(LinkSummary(link: link, waits: [:]) == .introducing(sent: 2, total: 3))
    }





}
