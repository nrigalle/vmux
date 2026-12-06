import Foundation
import Testing
@testable import CmuxTrace

/// What the hub, the sidebar and the counts show of a member, from the app's sight of it.
@Suite("Member activity")
struct LinkMemberActivityTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let lead = UUID()
    private let worker = UUID()
    private let start = Date(timeIntervalSince1970: 1_900_000_000)

    /// The four levels in their normal line, the team made at `start`.
    private func team() -> SessionLink {
        var members = [(ceo, "Alice"), (cto, "Bob"), (lead, "Kernels"), (worker, "Tests")].map {
            SessionLinkMember(panelID: $0.0, sessionID: nil, provider: .claude, name: $0.1, role: "")
        }
        members[2].rank = .technicalLead
        members[3].rank = .worker
        members[3].supervisor = lead
        var link = SessionLink(workspaceID: UUID(), members: members, brief: "", createdAt: start)
        link.setCEO(ceo)
        link.setCTO(cto)
        link.log = []
        return link
    }

    /// Parking wins over any sight; a stop held by the person is a question; a stop on a
    /// provider error reads stopped, as any other; no sight is unknown, never working.
    @Test func memberActivityFollowsTheSight() {
        var link = team()
        #expect(link.memberActivity(of: worker, sight: .working(since: start)) == .working(since: start))
        #expect(link.memberActivity(of: worker, sight: .stopped(since: start, personWait: .question)) == .atQuestion(.question))
        #expect(link.memberActivity(of: worker, sight: .stopped(since: start)) == .stopped(since: start))
        #expect(link.memberActivity(of: worker, sight: .exited(since: .distantPast)) == .exited(lastSeen: nil))
        if case .unknown = link.memberActivity(of: worker, sight: nil) {} else { Issue.record("No sight must read unknown.") }
        link.members[3].parking = SessionLinkParking(phase: .parked, by: lead, why: nil, sessionID: nil, at: start)
        #expect(link.memberActivity(of: worker, sight: .working(since: start)) == .parked)
    }
}
