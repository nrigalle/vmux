import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// Checks roster activity totals and exclusion of departed members.
@MainActor
struct HubRosterTests {
    /// Parking records remain recoverable without inflating current team totals.
    @Test func retiringParkedAndFailedMembersStayInHistoryOnly() throws {
        var (link, _, _, _, workers) = HubVASTests.withTechnicalLead()
        let worker = workers[0]
        let now = Date()
        try link.letGo(worker, by: .owner, why: nil, now: now)
        #expect(HubRoster.members(in: link).count == 4)
        #expect(LinkSummary(link: link, waits: [:], activity: { _ in .working }) == .members(total: 4, working: 4))
        let parked = link.confirmLetGo(worker, now: now)
        #expect(parked)
        #expect(HubRoster.members(in: link).count == 4)
        #expect(HubDetailsTeam(link: link, waits: [:], modelID: { _ in nil }).rows.count == 5)
        let failed = link.parkingFailed(worker, during: .bringingBack, reason: "Session unavailable", now: now)
        #expect(failed)
        #expect(HubRoster.members(in: link).count == 4)
        let returned = link.confirmBroughtBack(worker, now: now)
        #expect(returned)
        #expect(HubRoster.members(in: link).count == 5)
    }

    /// A stale working hook cannot override current terminal availability in any count.
    @Test func summariesAndDetailRowsAgreeForEveryWait() {
        let (link, ceo, _, _, _) = HubVASTests.withTechnicalLead()
        for wait: SessionLinkWait in [.notRunning, .asleep, .atQuestion] {
            let waits = [ceo: wait]
            let activity: (UUID) -> HubMemberActivity? = { _ in .working }
            #expect(LinkSummary(link: link, waits: waits, activity: activity) == .members(total: 5, working: 4))
            let details = HubDetailsTeam(link: link, waits: waits, activity: activity, modelID: { _ in nil })
            #expect(details.rows.filter { $0.state().isWorking }.count == 4)
            let conversation = SessionLinkConversation(agents: Set(link.members.map(\.panelID)))
            let summary = HubHome.summary(of: conversation, posts: [], in: link)
            #expect(summary.working(waits: waits, activity: activity).count == 4)
        }
    }

    /// Missing observations never prove activity; pausing delivery does not stop observed work.
    @Test func unknownActivityAndDeliveryPauseRemainDistinct() {
        var (link, _, _, _, _) = HubVASTests.withTechnicalLead()
        #expect(LinkSummary(link: link, waits: [:]) == .members(total: 5, working: 0))
        link.state = .paused(reason: .byPerson)
        #expect(LinkSummary(link: link, waits: [:], activity: { _ in .working }) == .members(total: 5, working: 5))
    }

    /// Duplicated membership records or overlapping links never invent another terminal.
    @Test func linkedTerminalCountsAreUnique() {
        var (link, _, _) = HubVASTests.justStarted()
        link.members.append(link.members[0])
        #expect(HubRoster.members(in: link).count == 2)
        #expect(HubRoster.count(in: [link, link]) == 2)
    }

    /// A historical member cannot inherit a stale running label from its former terminal.
    @Test func departedMemberActivityStaysEnded() throws {
        var (link, _, _, _, workers) = HubVASTests.withTechnicalLead()
        let index = try #require(link.members.firstIndex { $0.panelID == workers[0] })
        link.members[index].leftAt = Date()
        let member = try #require(HubMember.of(workers[0], in: link))
        let live = HubLive(activity: { _ in .working })
        let state = live.state(of: member, waits: [:], in: link)
        #expect(!state.isWorking)
        #expect(state.word == HubStaffLabel.of(member.id, in: link, wait: nil).word)
    }

    /// Missing evidence must not collapse into stopped or working.
    @Test func verifiedActivityBridgePreservesUncertainty() {
        let unknown = HubMemberState(activity: HubMemberActivity(.unknown(evidence: "No current hook")))
        #expect(unknown.word == "Unknown")
        #expect(unknown.detail == "No current hook")
        #expect(!unknown.isStopped && !unknown.isWorking)
        let exited = HubMemberState(activity: HubMemberActivity(.exited(lastSeen: nil)))
        #expect(exited.word == "Not running")
        #expect(!exited.isWorking)
    }
}
