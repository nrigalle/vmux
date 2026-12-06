import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// What hiring adds to the Details page: the members still there, hires on their way in, what a
/// row's menu offers for a level and for leaving, and what the team's hires may do.
@MainActor
struct HubDetailsHiringTests {
    private func details(_ team: HubMockupTeam, models: [UUID: String] = [:]) -> HubDetailsTeam {
        HubDetailsTeam(link: team.link, waits: team.waits) { models[$0.panelID] }
    }

    // MARK: Rows

    @Test func theTableListsTheMembersStillInTheTeam() {
        var team = HubMockupTeam.withHires()
        #expect(details(team).rows.map(\.member.member.name) == ["CEO", "Backend", "Tests", "Frontend", "Review"])

        team.dismiss(team.tests, by: team.backend, at: team.time(15, 2))
        #expect(details(team).rows.map(\.member.member.name) == ["CEO", "Backend", "Frontend", "Review"])
        #expect(details(team).entries.count == 4)
    }

    @Test func aHireShowsWhatTheAppStartedItWithAndALinkedSessionWhatItsSessionSays() {
        let team = HubMockupTeam.withHires()
        // The hire's own session may name another model: the app started it, and knows.
        let rows = details(team, models: [team.tests: "claude-haiku-4-5", team.backend: "gpt-6.1-sol"]).rows
        #expect(rows.first { $0.member.id == team.tests }?.model == "Claude Opus 5.5 · high")
        #expect(rows.first { $0.member.id == team.review }?.model == "Codex GPT-6.1 Sol · medium")
        #expect(rows.first { $0.member.id == team.backend }?.model == "Codex GPT-6.1 Sol")
        #expect(rows.first { $0.member.id == team.frontend }?.model == "Claude")
    }

    @Test func aHireThatIsStartingStandsUnderItsHirerAfterTheMembersItAlreadyHas() {
        var team = HubMockupTeam.withHires()
        team.pendingHire("Load", role: "Load tests", by: team.backend, at: team.time(15, 10), provider: .codex, model: "gpt-6.1-sol", effort: "medium")
        team.pendingHire("Docs", as: .technicalLead, role: "Writes the changelog", by: team.ceo, at: team.time(15, 11), failed: "The model is not installed.")

        let entries = details(team).entries
        let shape = entries.map { entry -> String in
            switch entry {
            case let .member(row): "\(row.depth) \(row.member.member.name)"
            case let .pending(row): "\(row.depth) (\(row.hire.name))"
            }
        }
        // Backend's hire comes after Tests, which Backend already has; a lead on its way in
        // stands at the top, after the leads already there.
        #expect(shape == ["0 CEO", "2 Backend", "3 Tests", "3 (Load)", "2 Frontend", "3 Review", "0 (Docs)"])

        guard case let .pending(load) = entries[3], case let .pending(docs) = entries[6] else {
            Issue.record("The hires on their way in are not where they belong")
            return
        }
        #expect(load.hirerName == "Backend")
        // The color the team keeps for it, which it will have as a member: the sixth.
        #expect(load.hire.colorIndex == 5)
        #expect(load.model == "Codex GPT-6.1 Sol · medium")
        #expect(load.tag == .worker)
        #expect(load.stateWord == "Starting")
        #expect(load.reason == nil)
        #expect(docs.tag == .technicalLead)
        #expect(docs.stateWord == "Did not start")
        #expect(docs.reason == "The model is not installed.")
        // Never a member: the members' rows are the five of before.
        #expect(details(team).rows.count == 5)
    }

    @Test func aRowOnItsWayInReadsAsOneSentence() {
        var team = HubMockupTeam.withHires()
        team.pendingHire("Docs", as: .technicalLead, role: "Writes the changelog", by: team.ceo, at: team.time(15, 11), failed: "The model is not installed.")
        guard case let .pending(docs)? = details(team).entries.last else {
            Issue.record("No hire on its way in")
            return
        }
        #expect(docs.accessibilitySentence == "Docs, Technical lead, Writes the changelog, Claude Opus 5.5 · high, hired by CEO, Did not start, The model is not installed.")
    }

    @Test func aHireWhoseHirerLeftIsStillShown() {
        var team = HubMockupTeam.withHires()
        team.dismiss(team.tests, by: team.backend, at: team.time(15, 12))
        // As a file read at launch may still hold it: a hire of a member that is gone.
        team.pendingHire("Load", by: team.tests, at: team.time(15, 10), failed: "Tests left before it started.")
        guard case let .pending(load)? = details(team).entries.last else {
            Issue.record("The hire was lost with its hirer")
            return
        }
        #expect(load.depth == 0)
        #expect(load.hirerName == "Tests")
    }

    @Test func clearingAFailedHireRemovesItAndNeverOneThatIsStarting() throws {
        let window = try HubTestWindow()
        let link = try window.link(["Alpha", "Bravo"])
        let alpha = link.members[0].panelID
        window.model.links.update(link.id) { link in
            HubTeamFixtures.addPendingHire("Docs", requestID: "request-docs", by: alpha, failed: "No room", to: &link)
            HubTeamFixtures.addPendingHire("Load", requestID: "request-load", by: alpha, to: &link)
        }
        #expect(HubPendingHire.all(in: try #require(window.model.links.link(link.id))).count == 2)

        // One that is starting is the app's to finish or to fail.
        window.model.links.hubClearFailedHire("request-load", in: link.id)
        #expect(HubPendingHire.all(in: try #require(window.model.links.link(link.id))).count == 2)
        window.model.links.hubClearFailedHire("request-docs", in: link.id)
        #expect(HubPendingHire.all(in: try #require(window.model.links.link(link.id))).map(\.name) == ["Load"])
    }

    // MARK: The row's menu

    // MARK: Leaving

    // MARK: What the page asks of the model and of the app

    // MARK: What hires may do

    @Test func whatATeamsHiresMayDoIsChangedOnThePageAndSaved() throws {
        let window = try HubTestWindow()
        let link = try window.link(["Alpha", "Bravo"])
        let controller = HubDetailsController(model: window.model, linkID: link.id, focusTerminal: { _ in }, deliverNow: {})
        // No team at hand reads as the choice the window that starts one opens on.
        #expect(HubHirePermissions(of: nil) == .withoutAsking)

        controller.setHirePermissions(.askFirst)
        #expect(HubHirePermissions(of: window.model.links.link(link.id)) == .askFirst)
        controller.setHirePermissions(.withoutAsking)
        #expect(HubHirePermissions(of: window.model.links.link(link.id)) == .withoutAsking)
    }

}
