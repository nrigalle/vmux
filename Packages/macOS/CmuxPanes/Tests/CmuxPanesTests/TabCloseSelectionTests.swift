import Bonsplit
import Foundation
import Testing
@testable import CmuxPanes

/// Turn 73 review (D11, P1): a close the team code makes on its own never moves the person's
/// selected tab or typing. Closing a background worker beside the selected lead keeps the lead.
@Suite("Tab close selection")
@MainActor
struct TabCloseSelectionTests {
    private let lead = TabID()
    private let w1 = TabID()
    private let w2 = TabID()

    @Test func anAutomaticCloseOfABackgroundTabSelectsNothingElse() {
        let target = TabCloseSelection.target(closing: w1, tabs: [lead, w1, w2], selected: lead, keepSelection: true)
        #expect(target == nil)
    }

    @Test func anAutomaticCloseOfTheSelectedTabStillPicksANeighbour() {
        // The pane must show something; focus elsewhere is not touched by the workspace.
        let target = TabCloseSelection.target(closing: w1, tabs: [lead, w1, w2], selected: w1, keepSelection: true)
        #expect(target == w2)
    }

    @Test func theUsersOwnCloseKeepsCmuxsNeighbourRule() {
        #expect(TabCloseSelection.target(closing: w1, tabs: [lead, w1, w2], selected: lead, keepSelection: false) == w2)
        #expect(TabCloseSelection.target(closing: w2, tabs: [lead, w1, w2], selected: lead, keepSelection: false) == w1)
        #expect(TabCloseSelection.target(closing: lead, tabs: [lead], selected: lead, keepSelection: false) == nil)
    }

    @Test func bonsplitKeepsTheSelectedTabWhenABackgroundTabCloses() throws {
        let controller = BonsplitController()
        let pane = try #require(controller.focusedPaneId)
        let welcome = controller.tabs(inPane: pane).map(\.id)
        let leadTab = try #require(controller.createTab(title: "lead", inPane: pane))
        let w1Tab = try #require(controller.createTab(title: "w1", inPane: pane))
        _ = try #require(controller.createTab(title: "w2", inPane: pane))
        for tab in welcome { _ = controller.closeTab(tab) }
        controller.selectTab(leadTab)

        #expect(controller.closeTab(w1Tab))

        #expect(controller.selectedTab(inPane: pane)?.id == leadTab)
    }
}

/// Turn 74 review (P2): an automatic close of a background tab restores no focus at all, so
/// typing in the hub or a terminal's Find stays there.
@Suite("Tab close focus")
struct TabCloseFocusTests {
    @Test func anAutomaticBackgroundCloseRestoresNoFocus() {
        #expect(!TabCloseSelection.restoresFocus(automatic: true, closedHeldFocus: false))
    }

    @Test func closingTheFocusedTabOrAUserCloseRestoresFocus() {
        #expect(TabCloseSelection.restoresFocus(automatic: true, closedHeldFocus: true))
        #expect(TabCloseSelection.restoresFocus(automatic: false, closedHeldFocus: false))
        #expect(TabCloseSelection.restoresFocus(automatic: false, closedHeldFocus: true))
    }
}
