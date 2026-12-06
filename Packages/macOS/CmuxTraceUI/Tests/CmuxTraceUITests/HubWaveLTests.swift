import AppKit
import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

// Wave L, the hub's part (item 36 of the plan, his words of 7 Oct 16:39 and 16:45): no warning
// tells him to write to a member past the CEO (L2), and each team carries a short project name,
// set when it starts and shown in Details (L3).

@MainActor
struct HubWaveLTests {
    private let start = HubDetailsFixtures.start.addingTimeInterval(60 * 60)
    private let format = HubDetailsFixtures.format

    // MARK: L3 project name

    @Test func theStartWindowSuggestsTheWorkspacesNameAndChecksIt() {
        // Prefilled from the workspace, made unique among the live teams.
        #expect(TeamStartDraft.suggestedProjectName(workspaceName: "billing export", taken: []) == "billing-export")
        #expect(TeamStartDraft.suggestedProjectName(workspaceName: "billing export", taken: ["Billing-Export"]) == "billing-export-2")
        var draft = TeamStartDraft(brief: "Debug the export.", projectName: "Lotus")
        #expect(draft.projectNameRefusal(taken: ["Docs"]) == nil)
        #expect(draft.canStart(taken: ["Docs"]))
        draft.projectName = "  "
        #expect(draft.projectNameRefusal(taken: []) == "Give the project a name.")
        draft.projectName = "lotus_v2"
        #expect(draft.projectNameRefusal(taken: []) == "Use letters, digits, - and . only, up to 24.")
        draft.projectName = String(repeating: "a", count: 25)
        #expect(draft.projectNameRefusal(taken: []) == "Use letters, digits, - and . only, up to 24.")
        draft.projectName = "LOTUS"
        #expect(draft.projectNameRefusal(taken: ["lotus"]) == "Another team is called lotus.")
        #expect(!draft.canStart(taken: ["lotus"]))
    }

    @Test func startingSavesTheNameHeChoseOnTheTeam() async throws {
        let window = try HubTestWindow()
        let team = try window.link(["CEO", "CTO"])
        let actions = TraceSidebarActions(
            selectWorkspace: { _ in }, focusTerminal: { _, _ in }, addWorkspace: { _, _ in }, closeWorkspace: { _ in },
            startSessions: { _, _ in }, codexModels: { [] }, resumeSession: { _ in }, useClassicSidebar: {},
            startVAS: { _, _, _ in .started(linkID: team.id) }
        )
        let sheets = TraceSheetsModifier(model: window.model, settings: window.model.settings, actions: actions)
        let refusal = await sheets.startVAS(inWorkspace: window.workspaceID, brief: "Debug the export.", hires: .withoutAsking, projectName: " Lotus ")
        #expect(refusal == nil)
        #expect(window.model.links.link(team.id)?.projectName == "Lotus")
    }

    @Test func detailsSaysTheProjectName() throws {
        let now = start
        #expect(HubDetailsHeading.subtitle(project: "Lotus", memberCount: 5, startedAt: now, now: now, format: format).hasPrefix("Lotus · 5 members · "))
        #expect(HubDetailsHeading.subtitle(project: nil, memberCount: 5, startedAt: now, now: now, format: format).hasPrefix("5 members · "))
        // Rendered: the start window with its name field, and the Details header.
        for scheme in [ColorScheme.dark, .light] {
            let sheet = TeamStartSheet(
                workspaceName: "billing-export", start: { _, _, _ in nil }, cancel: {},
                draft: TeamStartDraft(brief: "Debug the Lotus layout export.", projectName: "billing-export")
            )
            try ViewRenderer.write(sheet, named: "wave-l-start-\(scheme == .dark ? "dark" : "light")", size: CGSize(width: 560, height: 640), scheme: scheme)
            let refused = TeamStartSheet(
                workspaceName: "billing-export", start: { _, _, _ in nil }, cancel: {},
                draft: TeamStartDraft(brief: "Debug the Lotus layout export.", projectName: "lotus_v2")
            )
            try ViewRenderer.write(refused, named: "wave-l-start-refused-\(scheme == .dark ? "dark" : "light")", size: CGSize(width: 560, height: 660), scheme: scheme)
        }
        var (link, _, _, _, _) = HubVASTests.withTechnicalLead()
        link.projectName = "Lotus"
        let page = HubDetailsContent(
            title: "billing-export", subtitle: HubDetailsHeading.subtitle(project: link.projectName, memberCount: 5, startedAt: now, now: now, format: format),
            link: link, waits: [:], team: HubDetailsTeam(link: link, waits: [:]) { _ in nil }, back: {},
            actions: { _ in HubDetailsRowActions(openTerminal: {}) }
        )
        for scheme in [ColorScheme.dark, .light] {
            try ViewRenderer.write(page.background(Color.traceCanvas), named: "wave-l-details-\(scheme == .dark ? "dark" : "light")", size: CGSize(width: 1_000, height: 260), scheme: scheme)
        }
    }

    // MARK: Turn 62: his reply answers the question

    // MARK: L8 a withdrawn decision

    // MARK: L16 a pause for closed terminals (his live team, 17:36)

    // MARK: L18 every waiting card can be declined (his SIM-244 team, 17:42)

    /// Model turn 73: a team folder that could not be made refuses the start with its reason.
    /// The window says it, and its button reads Retry: one click starts again, with the same
    /// choices. Any other failure keeps Start team.
    @Test func aTeamFolderFailureOffersRetry() async throws {
        let folder = SessionLink.teamFolderReasonStart + " at /tmp/x: Permission denied. Nothing was started; fix it, then try again."
        #expect(TeamStartDraft.startTitle(after: folder) == "Retry")
        #expect(TeamStartDraft.startTitle(after: "The CEO could not be started: Codex is not installed.") == "Start team")
        #expect(TeamStartDraft.startTitle(after: nil) == "Start team")
        // The reason reaches the window as the app gave it.
        let window = try HubTestWindow()
        var calls = 0
        let actions = TraceSidebarActions(
            selectWorkspace: { _ in }, focusTerminal: { _, _ in }, addWorkspace: { _, _ in }, closeWorkspace: { _ in },
            startSessions: { _, _ in }, codexModels: { [] }, resumeSession: { _ in }, useClassicSidebar: {},
            startVAS: { _, _, _ in
                calls += 1
                return .failed(folder)
            }
        )
        let sheets = TraceSheetsModifier(model: window.model, settings: window.model.settings, actions: actions)
        #expect(await sheets.startVAS(inWorkspace: window.workspaceID, brief: "Debug the export.", hires: .withoutAsking) == folder)
        #expect(calls == 1)
        for scheme in [ColorScheme.dark, .light] {
            let refused = TeamStartSheet(
                workspaceName: "billing-export", start: { _, _, _ in nil }, cancel: {},
                draft: TeamStartDraft(brief: "Debug the Lotus layout export.", projectName: "billing-export"), refusal: folder
            )
            try ViewRenderer.write(refused, named: "wave-n-start-folder-failed-\(scheme == .dark ? "dark" : "light")", size: CGSize(width: 560, height: 660), scheme: scheme)
        }
    }
}
