import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// What the Details page does to the window's state: when it shows, how it is left, and what
/// each choice on a member's row changes.
@MainActor
@Suite("Hub details page")
struct HubDetailsPageTests {
    private let workspace = UUID()
    private let otherWorkspace = UUID()
    private let alpha = UUID()
    private let bravo = UUID()
    private let charlie = UUID()

    /// A window's sidebar over two workspaces, the first one selected. Nothing is read from or
    /// written to disk: the sessions model is never started.
    private func sidebar() -> TraceSidebarModel {
        let zone = TimeZone(identifier: "UTC")!
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("cmux-hub-details-\(UUID().uuidString)")
        let sessions = TraceSessionsModel(
            index: SessionIndex(configuration: SessionIndexConfiguration(claudeHomes: [], codexHome: nil, timeZone: zone, cacheURL: nil)),
            pinStore: SessionPinStore(fileURL: scratch.appendingPathComponent("pins.json")),
            nameStore: SessionNameStore(fileURL: scratch.appendingPathComponent("names.json")),
            placementDirectory: AgentHookSessionDirectory(stateDirectory: scratch.appendingPathComponent("state")),
            watcher: TranscriptChangeWatcher(folders: []),
            timeZone: zone
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let model = TraceSidebarModel(sessions: sessions, calendar: calendar)
        model.update(workspaces: [snapshot(workspace, "Billing export"), snapshot(otherWorkspace, "")], selectedWorkspaceID: workspace)
        return model
    }

    private func snapshot(_ id: UUID, _ title: String) -> TraceWorkspaceSnapshot {
        TraceWorkspaceSnapshot(
            id: id, title: title, directory: nil, gitBranch: nil, isGitDirty: false, pullRequestNumber: nil,
            listeningPorts: [], unreadCount: 0, latestNotificationText: nil, isPinned: false, agentPanels: []
        )
    }

    /// Starts a team of three in a workspace and gives its id.
    private func team(in model: TraceSidebarModel, workspace: UUID? = nil, panels: [UUID]? = nil) throws -> UUID {
        let panels = panels ?? [alpha, bravo, charlie]
        let names = ["Alpha", "Bravo", "Charlie"]
        return try model.links.create(
            workspaceID: workspace ?? self.workspace, workspaceName: "Billing export",
            members: zip(panels, names).map { SessionLinkMember(panelID: $0, sessionID: nil, provider: .claude, name: $1, role: "") },
            brief: ""
        )
    }

    /// What the page asked of the app, in order.
    @MainActor
    private final class Calls {
        var focused: [UUID] = []
        var deliveries = 0
        /// Whether the page was still showing when a terminal was asked for.
        var pageWasShowingAtFocus: [Bool] = []
    }

    private func controller(_ model: TraceSidebarModel, _ linkID: UUID, _ calls: Calls) -> HubDetailsController {
        HubDetailsController(
            model: model, linkID: linkID,
            focusTerminal: { panelID in
                calls.pageWasShowingAtFocus.append(model.hubDetailsLinkID != nil)
                calls.focused.append(panelID)
            },
            deliverNow: { calls.deliveries += 1 }
        )
    }

    // MARK: Showing

    @Test func thePageShowsForALiveTeamOfTheSelectedWorkspaceOnTheTerminalsPage() throws {
        let model = sidebar()
        let linkID = try team(in: model)
        #expect(model.hubDetailsLink == nil)

        model.hubDetailsLinkID = linkID
        #expect(model.hubDetailsLink?.id == linkID)

        // Another page, another workspace: the page is not shown, and comes back with them.
        model.page = .workflows
        #expect(model.hubDetailsLink == nil)
        model.page = .terminals
        model.update(workspaces: model.workspaces, selectedWorkspaceID: otherWorkspace)
        #expect(model.hubDetailsLink == nil)
        model.update(workspaces: model.workspaces, selectedWorkspaceID: workspace)
        #expect(model.hubDetailsLink?.id == linkID)

        // An ended team has no page.
        model.links.update(linkID) { $0.end() }
        #expect(model.hubDetailsLink == nil)
    }

    // MARK: Leaving

    @Test func backLeavesThePageAndOnlyItsOwn() throws {
        let model = sidebar()
        let linkID = try team(in: model)
        let calls = Calls()
        model.hubDetailsLinkID = linkID
        controller(model, linkID, calls).close()
        #expect(model.hubDetailsLinkID == nil)

        // A page left behind by another team does not close the one that shows now.
        let other = UUID()
        model.hubDetailsLinkID = other
        controller(model, linkID, calls).close()
        #expect(model.hubDetailsLinkID == other)
    }

    @Test func openingATerminalLeavesThePageFirstThenBringsTheTerminalForward() throws {
        let model = sidebar()
        let linkID = try team(in: model)
        let calls = Calls()
        model.hubDetailsLinkID = linkID
        controller(model, linkID, calls).actions(for: try #require(model.links.link(linkID)?.member(inPanel: bravo))).openTerminal()
        #expect(calls.focused == [bravo])
        #expect(calls.pageWasShowingAtFocus == [false])
        #expect(model.hubDetailsLinkID == nil)
        #expect(calls.deliveries == 0)
    }

    // MARK: A member's choices

    // MARK: Title

    @Test func theTitleKeepsTheTeamNameAmongSeveralTeams() throws {
        let model = sidebar()
        let calls = Calls()
        let linkID = try team(in: model)
        let link = try #require(model.links.link(linkID))
        #expect(controller(model, linkID, calls).title(of: link) == link.projectName)

        // A second team in the same workspace: each goes by its members, as in the hub's header.
        _ = try team(in: model, panels: [UUID(), UUID(), UUID()])
        let byMembers = controller(model, linkID, calls).title(of: link)
        #expect(byMembers == LinkPanelTitle.name(of: link))
        #expect(byMembers == link.projectName)

        // A workspace without a name.
        let unnamedID = try team(in: model, workspace: otherWorkspace, panels: [UUID(), UUID(), UUID()])
        let unnamed = try #require(model.links.link(unnamedID))
        #expect(controller(model, unnamedID, calls).title(of: unnamed) == unnamed.projectName)
    }

    // MARK: The page itself

    /// Draws the page the app mounts, from a window's own model, when `TRACE_RENDER_DIR` names a
    /// folder: a team that just started, its introductions still waiting.

}
