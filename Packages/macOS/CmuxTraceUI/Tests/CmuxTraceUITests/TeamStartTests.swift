import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// The window that starts a VAS: the brief, what its hires may do, and the two seats the app
/// creates (6 Oct 12:07). The app starts the CEO and the CTO; the window waits, then
/// closes on the new team, or says in plain words why it did not start.
@MainActor
@Suite("Starting a team")
struct TeamStartTests {
    /// What the window asked of the app.
    @MainActor
    final class Calls {
        var started: [(workspaceID: UUID, brief: String, hires: SessionLinkHirePermissions)] = []
    }

    private func sheets(_ window: HubTestWindow, calls: Calls, answer: @escaping @MainActor () -> HubStartResult) -> TraceSheetsModifier {
        let actions = TraceSidebarActions(
            selectWorkspace: { _ in }, focusTerminal: { _, _ in }, addWorkspace: { _, _ in }, closeWorkspace: { _ in },
            startSessions: { _, _ in }, codexModels: { [] }, resumeSession: { _ in }, useClassicSidebar: {},
            startVAS: { workspaceID, brief, hires in
                calls.started.append((workspaceID, brief, hires))
                return answer()
            }
        )
        return TraceSheetsModifier(model: window.model, settings: window.model.settings, actions: actions)
    }

    @Test func theWindowAsksForTheBriefAndWhatHiresMayDo() {
        var draft = TeamStartDraft()
        #expect(!draft.canStart)
        // The CEO starts on the brief, then briefs the CTO: without one both would sit idle.
        draft.brief = "   "
        #expect(!draft.canStart)
        draft.brief = "Debug the Lotus layout export."
        #expect(draft.canStart)
        #expect(draft.hires == .withoutAsking)
    }

    @Test func theSeatsShownAreTheOnesTheAppStarts() {
        // The choice of 6 Oct 12:40: Claude is the CTO and Codex the CEO.
        #expect(HubVASSeat.standard.map(\.line) == [
            "Codex GPT-6 Astra · ultra · without asking",
            "Claude Opus 5.5 · max · without asking",
        ])
        #expect(HubVASSeat.standard.map(\.title) == ["CEO", "CTO"])
    }

    @Test func startingAsksTheAppForTheTeamThenShowsIt() async throws {
        let window = try HubTestWindow()
        let team = try window.link(["CEO", "CTO"])
        let calls = Calls()
        window.model.sheet = .linkSessions(workspaceID: window.workspaceID)
        let refusal = await sheets(window, calls: calls) { .started(linkID: team.id) }
            .startVAS(inWorkspace: window.workspaceID, brief: " Debug the export. ", hires: .askFirst)
        #expect(refusal == nil)
        #expect(calls.started.count == 1)
        #expect(calls.started.first?.workspaceID == window.workspaceID)
        #expect(calls.started.first?.brief == "Debug the export.")
        #expect(calls.started.first?.hires == .askFirst)
        #expect(window.model.sheet == nil)
        #expect(window.model.panelLink?.id == team.id)
    }

    @Test func aStartThatFailsKeepsTheWindowOpenAndSaysWhy() async throws {
        let window = try HubTestWindow()
        let sheet = TraceSheet.linkSessions(workspaceID: window.workspaceID)
        window.model.sheet = sheet
        let refusal = await sheets(window, calls: Calls()) { .failed("The CEO could not be started: Codex is not installed.") }
            .startVAS(inWorkspace: window.workspaceID, brief: "Debug the export.", hires: .withoutAsking)
        #expect(refusal == "The CEO could not be started: Codex is not installed.")
        #expect(window.model.sheet == sheet)
        #expect(window.model.links.links.isEmpty)
    }

    @Test func theWindowSaysWhatItWaitsFor() {
        #expect(TeamStartDraft.startingText == "Starting the CEO and the CTO…")
        #expect(TeamStartDraft.startTitle == "Start team")
    }
}
