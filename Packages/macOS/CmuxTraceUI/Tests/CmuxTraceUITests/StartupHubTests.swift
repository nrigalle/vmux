import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// What the hub's own controls ask of the window's model.
@MainActor
@Suite("Startup hub")
struct StartupHubTests {
    @Test func detailsOpensTheTeamsPageAndClosesItWhenItAlreadyShows() throws {
        let window = try HubTestWindow()
        let team = try window.link(["Alpha", "Bravo"])
        let other = try window.link(["Charlie", "Delta"])
        let hub = StartupHub(model: window.model, linkID: team.id, focusTerminal: { _ in })

        #expect(!hub.isShowingDetails)
        hub.toggleDetails()
        #expect(window.model.hubDetailsLinkID == team.id)
        #expect(window.model.hubDetailsLink?.id == team.id)
        #expect(hub.isShowingDetails)

        // Pressed again while the page shows this team: back to the terminals.
        hub.toggleDetails()
        #expect(window.model.hubDetailsLinkID == nil)
        #expect(!hub.isShowingDetails)

        // While the page shows another team, the button brings this one's.
        window.model.hubDetailsLinkID = other.id
        #expect(!hub.isShowingDetails)
        hub.toggleDetails()
        #expect(window.model.hubDetailsLinkID == team.id)
    }

    @Test func openingATerminalFromTheHubClosesTheDetailsPageThatWouldHideIt() throws {
        let window = try HubTestWindow()
        let team = try window.link(["Alpha", "Bravo"])
        let model = window.model
        // What the page's state was at the moment the terminal was asked for, and which one.
        var asked: [(panelID: UUID, pageWasOpen: Bool)] = []
        let hub = StartupHub(model: model, linkID: team.id) { panelID in
            asked.append((panelID, model.hubDetailsLink != nil))
        }

        hub.toggleDetails()
        hub.openTerminal(team.members[1].panelID)
        #expect(asked.map(\.panelID) == [team.members[1].panelID])
        #expect(asked.map(\.pageWasOpen) == [false])
        #expect(model.hubDetailsLinkID == nil)

        // With no page open it only brings the terminal forward.
        hub.openTerminal(team.members[0].panelID)
        #expect(asked.count == 2)
        #expect(model.hubDetailsLinkID == nil)
    }

    /// Full screen covers the terminals: whatever needs them (a member's terminal, the Details
    /// page) ends it first, or it would hide what was asked for.
    @Test func aTerminalOrTheDetailsPageEndsFullScreen() throws {
        let window = try HubTestWindow()
        let team = try window.link(["Alpha", "Bravo"])
        let hub = StartupHub(model: window.model, linkID: team.id, focusTerminal: { _ in })

        window.model.settings.isHubFullScreen = true
        hub.openTerminal(team.members[1].panelID)
        #expect(!window.model.settings.isHubFullScreen)

        window.model.settings.isHubFullScreen = true
        hub.toggleDetails()
        #expect(!window.model.settings.isHubFullScreen)
        #expect(window.model.hubDetailsLinkID == team.id)
    }
}
