import Foundation
import Testing
@testable import CmuxTrace

/// The linked-sessions panel belongs to the workspace the person is in.
@MainActor
@Suite("Linked-sessions panel")
struct LinkPanelTests {
    private let linked = UUID()
    private let alsoLinked = UUID()
    private let plain = UUID()

    /// A sidebar over three workspaces, with its own throwaway preferences.
    private func sidebar(_ directory: TestDirectory) -> TraceSidebarModel {
        let zone = TimeZone(identifier: "UTC")!
        let sessions = TraceSessionsModel(
            index: SessionIndex(configuration: SessionIndexConfiguration(
                claudeHomes: [directory.url.appendingPathComponent("claude")],
                codexHome: directory.url.appendingPathComponent("codex"),
                timeZone: zone,
                cacheURL: nil
            )),
            pinStore: SessionPinStore(fileURL: directory.url.appendingPathComponent("pins.json")),
            nameStore: SessionNameStore(fileURL: directory.url.appendingPathComponent("names.json")),
            placementDirectory: AgentHookSessionDirectory(stateDirectory: directory.url.appendingPathComponent("state")),
            watcher: TranscriptChangeWatcher(folders: []),
            timeZone: zone
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let model = TraceSidebarModel(sessions: sessions, calendar: calendar)
        model.update(workspaces: [linked, alsoLinked, plain].map(workspace), selectedWorkspaceID: plain)
        return model
    }

    private func workspace(_ id: UUID) -> TraceWorkspaceSnapshot {
        TraceWorkspaceSnapshot(
            id: id, title: "w", directory: nil, gitBranch: nil, isGitDirty: false, pullRequestNumber: nil,
            listeningPorts: [], unreadCount: 0, latestNotificationText: nil, isPinned: false, agentPanels: []
        )
    }

    private func select(_ id: UUID, in model: TraceSidebarModel) {
        model.update(workspaces: model.workspaces, selectedWorkspaceID: id)
    }

    /// Links two fresh sessions of a workspace and returns the link.
    private func link(_ names: [String], in workspaceID: UUID, of model: TraceSidebarModel) -> SessionLink {
        let members = names.map { SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: $0, role: "") }
        let id = try! model.links.create(workspaceID: workspaceID, workspaceName: "w", members: members, brief: "", ceo: members.first?.panelID)
        return model.links.link(id)!
    }

    @Test func thePanelShowsOnlyInAWorkspaceWithLinkedSessions() throws {
        let model = sidebar(try TestDirectory())
        let first = link(["Lead", "Engineer"], in: linked, of: model)
        let second = link(["Author", "Reviewer"], in: alsoLinked, of: model)

        #expect(model.panelLink == nil)
        #expect(model.selectedWorkspaceLinks.isEmpty)

        select(linked, in: model)
        #expect(model.panelLink?.id == first.id)
        select(alsoLinked, in: model)
        #expect(model.panelLink?.id == second.id)
        select(plain, in: model)
        #expect(model.panelLink == nil)
    }

    @Test func hidingItInOneWorkspaceLeavesTheOthersAndIsRemembered() throws {
        let model = sidebar(try TestDirectory())
        let first = link(["Lead", "Engineer"], in: linked, of: model)
        let second = link(["Author", "Reviewer"], in: alsoLinked, of: model)

        select(linked, in: model)
        model.toggleLinkPanel()
        #expect(model.panelLink == nil)
        #expect(model.selectedWorkspaceLinks.map(\.id) == [first.id])

        select(alsoLinked, in: model)
        #expect(model.panelLink?.id == second.id)
        select(linked, in: model)
        #expect(model.panelLink == nil)

        model.toggleLinkPanel()
        #expect(model.panelLink?.id == first.id)
    }

    @Test func togglingDoesNothingWithoutLinkedSessions() throws {
        let model = sidebar(try TestDirectory())
        model.toggleLinkPanel()
        #expect(model.settings.linkPanelHiddenWorkspaces.isEmpty)
    }

    @Test func aWorkspaceWithSeveralLinksShowsTheChosenOneElseTheNewest() throws {
        let model = sidebar(try TestDirectory())
        let first = link(["Lead", "Engineer"], in: linked, of: model)
        let second = link(["Author", "Reviewer"], in: linked, of: model)
        select(linked, in: model)

        #expect(model.selectedWorkspaceLinks.map(\.id) == [first.id, second.id])
        #expect(model.panelLink?.id == second.id)

        model.showLink(first)
        #expect(model.panelLink?.id == first.id)

        // The chosen link ended: the panel falls back to the one still running.
        model.links.update(first.id) { $0.end() }
        #expect(model.panelLink?.id == second.id)
    }

    @Test func showingALinkBringsBackAHiddenPanel() throws {
        let model = sidebar(try TestDirectory())
        let first = link(["Lead", "Engineer"], in: linked, of: model)
        select(linked, in: model)
        model.toggleLinkPanel()
        #expect(model.panelLink == nil)

        model.showLink(first)
        #expect(model.panelLink?.id == first.id)
    }

    @Test func theWidthKeepsItsMinimumAndHasNoCap() throws {
        let model = sidebar(try TestDirectory())
        #expect(model.linkPanelWidth == TraceSettings.defaultLinkPanelWidth)
        model.linkPanelWidth = 100
        #expect(model.linkPanelWidth == TraceSettings.linkPanelWidthRange.lowerBound)
        model.linkPanelWidth = 9_000
        #expect(model.linkPanelWidth == 9_000)
    }

    @Test func aHiddenPanelStaysKnownAndAnUnlinkedWorkspaceShowsNothing() throws {
        let model = sidebar(try TestDirectory())
        let first = link(["Lead", "Engineer"], in: linked, of: model)
        #expect(model.linkPanelPresentation == .none)

        select(linked, in: model)
        #expect(model.linkPanelPresentation == .panel(linkID: first.id))
        model.toggleLinkPanel()
        // Hidden, not gone: the title bar's switch can open it again.
        #expect(model.linkPanelPresentation == .hidden(linkID: first.id))
        model.toggleLinkPanel()
        #expect(model.linkPanelPresentation == .panel(linkID: first.id))

        select(plain, in: model)
        #expect(model.linkPanelPresentation == .none)
    }

    @Test func theAppsOwnRightSidebarHidesThePanelAndShowingThePanelClosesIt() throws {
        let model = sidebar(try TestDirectory())
        let first = link(["Lead", "Engineer"], in: linked, of: model)
        select(linked, in: model)
        var closed = 0
        model.closeNativeRightSidebar = {
            closed += 1
            model.isNativeRightSidebarVisible = false
        }

        model.isNativeRightSidebarVisible = true
        #expect(model.linkPanelPresentation == .hidden(linkID: first.id))
        // The person's own choice is untouched: the panel was not hidden by them.
        #expect(model.settings.linkPanelHiddenWorkspaces.isEmpty)

        model.toggleLinkPanel()
        #expect(closed == 1)
        #expect(model.linkPanelPresentation == .panel(linkID: first.id))

        // Hidden by the person and the other sidebar open: one press shows the panel.
        model.toggleLinkPanel()
        model.isNativeRightSidebarVisible = true
        model.toggleLinkPanel()
        #expect(closed == 2)
        #expect(model.linkPanelPresentation == .panel(linkID: first.id))
    }

    /// A working team member needs no attention; only the person's concrete draft does.
    @Test func theSwitchCountsTheSessionsWaitingOnThePerson() throws {
        let model = sidebar(try TestDirectory())
        let first = link(["Lead", "Engineer", "Tests"], in: linked, of: model)
        select(linked, in: model)
        #expect(model.linkAttentionCount == 0)
        model.links.setWait(.notRunning, forPanel: first.members[1].panelID)
        #expect(model.linkAttentionCount == 0)
        select(plain, in: model)
        #expect(model.linkAttentionCount == 0)
    }

    /// The hidden panel counts owner messages without treating working members as person waits.
    @Test func theTitleBarSwitchFollowsTheWorkspace() throws {
        let model = sidebar(try TestDirectory())
        let first = link(["Lead", "Engineer"], in: linked, of: model)
        // Nothing to show in a workspace without linked sessions.
        #expect(model.linkPanelSwitch == .unavailable)

        select(linked, in: model)
        #expect(model.linkPanelSwitch == .hides)
        model.toggleLinkPanel()
        #expect(model.linkPanelSwitch == .shows(unread: 0, attention: 0))
        // Hidden, owner messages still count while working members need no attention.
        #expect(model.linkPanelSwitch == .shows(unread: 0, attention: 0))
        _ = try model.links.send(from: first.members[0].panelID, to: "@owner", text: "Done.")
        #expect(model.linkPanelSwitch == .shows(unread: 1, attention: 0))
        model.toggleLinkPanel()
        #expect(model.linkPanelSwitch == .hides)
    }

    /// The last team of a workspace ending does not take its chats out of reach: the hub stays
    /// there with that team, ended, and its switch hides and shows it.
    /// A workspace that never had a team shows nothing.
    @Test func aWorkspaceWhoseLastTeamEndedKeepsItsHub() throws {
        let model = sidebar(try TestDirectory())
        let first = link(["Lead", "Engineer"], in: linked, of: model)
        select(linked, in: model)
        model.links.update(first.id) { $0.end() }
        #expect(model.linkPanelPresentation == .panel(linkID: first.id))
        #expect(model.panelLink?.state == .ended)
        #expect(model.linkPanelSwitch == .hides)
        model.toggleLinkPanel()
        #expect(model.linkPanelPresentation == .hidden(linkID: first.id))
    }

    /// With no team running anywhere, a workspace without a team of its own (its team's workspace
    /// was closed) shows the newest ended team's hub, so the saved chats stay in reach. While a
    /// team runs somewhere, such a workspace shows nothing.
    @Test func theArchiveStaysReachableFromAWorkspaceWithoutATeam() throws {
        let model = sidebar(try TestDirectory())
        let first = link(["Lead", "Engineer"], in: linked, of: model)
        select(plain, in: model)
        #expect(model.linkPanelPresentation == .none)
        model.links.update(first.id) { $0.end() }
        #expect(model.linkPanelPresentation == .panel(linkID: first.id))
        #expect(model.linkPanelSwitch == .hides)
        _ = link(["Author", "Reviewer"], in: alsoLinked, of: model)
        #expect(model.linkPanelPresentation == .none)
    }
}
