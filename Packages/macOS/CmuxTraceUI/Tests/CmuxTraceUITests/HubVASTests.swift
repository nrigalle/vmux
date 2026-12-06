import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// A VAS as the owner shaped it on 6 Oct (12:07, 12:11): it starts with its CEO and its CTO, both
/// leads beside each other; every technical lead stands under the CTO, whoever proposed it;
/// workers under the technical lead that hired them. Each member's state says what is true.
@MainActor
struct HubVASTests {
    /// A VAS just started: its CEO and its CTO, nothing else.
    static func justStarted() -> (link: SessionLink, ceo: UUID, cto: UUID) {
        let ceo = UUID(), cto = UUID()
        var link = SessionLink(workspaceID: UUID(), members: [
            // His seats since 12:40: a Codex CEO, a Claude CTO.
            SessionLinkMember(panelID: ceo, sessionID: nil, provider: .codex, name: "CEO", role: "Plans, reports to you", rank: .technicalLead, hiredAt: Date(), model: "gpt-6-astra", effort: "ultra"),
            SessionLinkMember(panelID: cto, sessionID: nil, provider: .claude, name: "CTO", role: "", rank: .technicalLead, hiredAt: Date(), model: "claude-opus-5-5", effort: "max"),
        ], brief: "Debug the Lotus layout export.", createdAt: Date())
        link.setCEO(ceo)
        link.cto = cto
        return (link, ceo, cto)
    }

    /// His team's shape: the CEO, the CTO, a technical lead the plan lets hire, and the two
    /// workers it hired. The technical lead was proposed by the CEO: it still stands under the CTO.
    static func withTechnicalLead() -> (link: SessionLink, ceo: UUID, cto: UUID, lead: UUID, workers: [UUID]) {
        var (link, ceo, cto) = justStarted()
        let lead = UUID()
        let technical = SessionLinkMember(panelID: lead, sessionID: nil, provider: .claude, name: "Layout", role: "Finds where the layout export breaks", supervisor: ceo, rank: .technicalLead, hiredAt: Date(), model: "claude-opus-5-5", effort: "high")
        link.members.append(technical)
        let workers = [UUID(), UUID()]
        link.members.append(SessionLinkMember(panelID: workers[0], sessionID: nil, provider: .claude, name: "Fixtures", role: "Collects the failing files", supervisor: lead, rank: .worker, hiredAt: Date(), model: "claude-opus-5-5", effort: "medium"))
        link.members.append(SessionLinkMember(panelID: workers[1], sessionID: nil, provider: .codex, name: "Bisect", role: "Bisects the regression", supervisor: lead, rank: .worker, hiredAt: Date(), model: "gpt-6.1-sol", effort: "high"))
        for index in link.members.indices { link.members[index].colorIndex = index }
        return (link, ceo, cto, lead, workers)
    }

    private func details(_ link: SessionLink, activity: [UUID: HubMemberActivity] = [:]) -> HubDetailsTeam {
        HubDetailsTeam(link: link, waits: [:], activity: { activity[$0] }) { _ in nil }
    }

    // MARK: Who stands where

    @Test func aVASJustStartedShowsTheCTOReportingToTheCEO() {
        let (link, _, _) = Self.justStarted()
        let rows = details(link).rows
        #expect(rows.map(\.member.member.name) == ["CEO", "CTO"])
        #expect(rows.map(\.depth) == [0, 1])
        #expect(rows.map(\.reportsTo) == ["You", "CEO"])
        // A seat whose name already says it is not labelled twice.
        #expect(rows.map(\.tag) == [nil, nil])
        // What the CTO does reads on its row, also without a role of its own; another member
        // without one says nothing.
        #expect(rows[1].roleText == "Runs the technical leads")
        #expect(rows[0].roleText == "Plans, reports to you")
        var roleless = link
        roleless.members[0].role = ""
        #expect(details(roleless).rows[0].roleText == "")
    }

    @Test func theSeatsAreLabelledCEOAndCTOWhateverTheMembersAreCalled() {
        var (link, ceo, cto) = Self.justStarted()
        link.members[0].name = "Claude"
        link.members[1].name = "Codex"
        let rows = details(link).rows
        #expect(rows.map(\.tag) == [.ceo, .cto])
        #expect(rows.map(\.id) == [ceo, cto])
        #expect([HubDetailsTag.ceo, .cto, .technicalLead, .worker].map(\.text) == ["CEO", "CTO", "Technical lead", "Worker"])
    }

    @Test func theLabelsSayTheTeamsOwnWords() {
        // What every agent is told is what the person reads (the coordinator, 6 Oct 12:58).
        #expect(HubDetailsTag.cto.text == SessionLinkSeat.cto.title)
        #expect(HubDetailsTag.ceo.text == SessionLinkSeat.ceo.title)
        #expect(HubDetailsTag.technicalLead.text.lowercased() == SessionLinkRole.technicalLead.title)
        #expect(HubDetailsTag.worker.text.lowercased() == SessionLinkRole.worker.title)
    }

    @Test func everyTechnicalLeadStandsUnderTheCTOWhoeverProposedIt() {
        let (link, _, _, _, _) = Self.withTechnicalLead()
        let rows = details(link).rows
        #expect(rows.map { String(repeating: "  ", count: $0.depth) + $0.member.member.name } == ["CEO", "  CTO", "    Layout", "      Fixtures", "      Bisect"])
        #expect(rows.map(\.reportsTo) == ["You", "CEO", "CTO", "Layout", "Layout"])
        #expect(rows.map(\.tag) == [nil, nil, .technicalLead, .worker, .worker])
    }

    @Test func theMembersOfAConversationAreListedCEOAndCTOFirst() {
        let (link, ceo, cto, lead, workers) = Self.withTechnicalLead()
        let conversation = SessionLinkConversation(agents: Set([workers[1], lead, cto, ceo]))
        let members = HubHome.members(of: conversation, in: link)
        #expect(HubTeamTree(link: link).ordered(members).map(\.member.name) == ["CEO", "CTO", "Layout", "Bisect"])
        #expect(HubTeamTree(link: link).level(of: lead) == .technicalLead)
    }

    // MARK: What each member is doing

    @Test func eachStateSaysWhatIsTrueAndAnIdleMemberSaysSinceWhen() {
        let now = Date(timeIntervalSince1970: 1_791_300_000)
        func state(_ activity: HubMemberActivity) -> HubMemberState {
            HubMemberState(activity: activity, now: now)
        }
        #expect(state(.working).word == "Working")
        #expect(state(.working).isWorking)
        #expect(state(.stopped(since: now.addingTimeInterval(-3 * 60))).word == "Stopped · 3 min")
        // Idle is normal, never amber however long (target design: zero false warnings).
        #expect(state(.stopped(since: now.addingTimeInterval(-12 * 60))).word == "Stopped · 12 min")
        #expect(state(.stopped(since: now.addingTimeInterval(-75 * 60))).word == "Stopped · 1 h 15 min")
        #expect(state(.stopped(since: now.addingTimeInterval(-20))).word == "Stopped · <1 min")
    }

    /// A question can hold an active turn; neither activity nor a stale Stop hides the wait.
    @Test func confirmedDialogTakesPrecedenceOverTurnActivity() {
        for activity: HubMemberActivity? in [.working, .stopped(since: Date()), nil] {
            let state = HubMemberState(activity: activity, wait: .atQuestion)
            #expect(state.word == "Awaiting answer")
            #expect(state.detail == "Messages wait until the terminal's question or approval is resolved.")
            #expect(!state.isWorking)
            #expect(!state.isStopped)
        }
        #expect(HubMemberState(activity: .working, wait: nil).isWorking)
    }

    @Test func theDetailsPageShowsWhatTheAppSaysEachMemberIsDoing() {
        let (link, ceo, cto, lead, _) = Self.withTechnicalLead()
        let since = Date().addingTimeInterval(-7 * 60)
        let rows = details(link, activity: [ceo: .working, cto: .stopped(since: since)]).rows
        #expect(rows.first { $0.id == ceo }?.activity == .working)
        #expect(rows.first { $0.id == cto }?.activity == .stopped(since: since))
        #expect(rows.first { $0.id == lead }?.activity == nil)
        // A member the app says nothing about reads as before, from its screen.
        #expect(rows.last?.activity == nil)
    }

    // MARK: Hires that did not start

    @Test func aRefusalTurnsTheHireIntoOneThatDidNotStartAndSaysWhoAndWhy() {
        var (link, _, _, lead, _) = Self.withTechnicalLead()
        // A hire the team could not start: its row says why and who asked for it.
        HubTeamFixtures.addPendingHire(
            "Profiler", role: "Profiles the export", requestID: "request-profiler", by: lead,
            failed: "Refused by CTO: the loop is known, a worker would not help.", to: &link
        )
        guard case let .pending(row)? = details(link).entries.last else {
            Issue.record("The refused hire is gone")
            return
        }
        #expect(row.hasFailed)
        #expect(row.reason == "Refused by CTO: the loop is known, a worker would not help.")
        #expect(row.hirerName == "Layout")
        _ = lead
    }

}
