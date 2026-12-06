import AppKit
import CmuxTrace
import SwiftUI
import Testing
@testable import CmuxTraceUI

// Nested in the hub's keyboard tests so that all of them run one at a time: see there.
extension HubKeyboardTests {
/// The team's Details page and the keyboard: it has it each time it shows, so Escape always
/// closes it and nothing typed reaches a terminal it covers. Read from a window laid out as the
/// app's is (see ``HubKeyboardLab``), never shown.
@MainActor
@Suite("Details page")
struct DetailsPage {
    /// What the app's SwiftUI tree draws: the Details page over the room of the terminals
    /// while the model asks for it, and the hub beside it.
    private struct Layout: View {
        let model: TraceSidebarModel
        let linkID: UUID
        let navigation: HubNavigation
        let rule: AppKeyboardRule

        var body: some View {
            ZStack {
                Color.clear
                if let link = model.hubDetailsLink {
                    HubDetailsPage(model: model, linkID: link.id, focusTerminal: { _ in })
                        .id(link.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // The room the terminals have: the hub keeps its own.
                        .padding(.trailing, CGFloat(model.linkPanelWidth))
                }
            }
            .overlay(alignment: .trailing) {
                StartupHub(model: model, linkID: linkID, navigation: navigation, focusTerminal: { _ in })
                    .background(HubAnchor(rule: rule))
            }
            // As the app does: the page held the keyboard while it covered the terminals.
            .onChange(of: model.hubDetailsLink?.id) { shown, showing in
                if shown != nil, showing == nil { rule.detailsClosed() }
            }
        }
    }

    /// A window on a team's workspace, the keyboard in its terminal.
    @MainActor
    private struct Scene {
        let test: HubTestWindow
        let team: SessionLink
        let navigation: HubNavigation
        let lab: HubKeyboardLab

        var model: TraceSidebarModel { test.model }

        /// Whether the page shows.
        var showsDetails: Bool { model.hubDetailsLink != nil }

        /// The Details button of the hub.
        func openDetails() async {
            model.hubDetailsLinkID = team.id
            await lab.settle()
        }
    }

    private func scene() async throws -> Scene {
        let test = try HubTestWindow()
        let team = try test.link(["Alpha", "Bravo"])
        let navigation = HubNavigation()
        let model = test.model
        let lab = HubKeyboardLab(hubWidth: CGFloat(model.linkPanelWidth)) { rule in
            Layout(model: model, linkID: team.id, navigation: navigation, rule: rule)
        }
        lab.rule.coversTerminals = { model.hubDetailsLink != nil }
        lab.window.makeFirstResponder(lab.terminal)
        await lab.settle()
        return Scene(test: test, team: team, navigation: navigation, lab: lab)
    }

    @Test func thePageHasTheKeyboardWhenItShows() async throws {
        let scene = try await scene()
        await scene.openDetails()
        #expect(scene.showsDetails)
        // Nothing typed reaches the terminal under it.
        await scene.lab.type("abc")
        #expect(scene.lab.terminal.typed.isEmpty)
        #expect(scene.lab.keyboard !== scene.lab.terminal)
        // Escape closes it, and the terminal has the keyboard again.
        await scene.lab.pressEscape()
        #expect(!scene.showsDetails)
        #expect(scene.lab.keyboard === scene.lab.terminal)
    }

    @Test func thePageHasTheKeyboardAgainWhenItsWorkspaceComesBack() async throws {
        let scene = try await scene()
        await scene.openDetails()
        // Another workspace: the page does not show there, and that workspace's terminal has
        // the keyboard.
        scene.test.showAnotherWorkspace(true)
        await scene.lab.settle()
        #expect(!scene.showsDetails)
        scene.lab.window.makeFirstResponder(scene.lab.terminal)
        await scene.lab.settle()
        // Back: the page is there again, and so is its keyboard.
        scene.test.showAnotherWorkspace(false)
        await scene.lab.settle()
        #expect(scene.showsDetails)
        await scene.lab.type("abc")
        #expect(scene.lab.terminal.typed.isEmpty)
        #expect(scene.lab.keyboard !== scene.lab.terminal)
        await scene.lab.pressEscape()
        #expect(!scene.showsDetails)
    }

    @Test func aTerminalThatTakesTheKeyboardUnderThePageLosesItAgain() async throws {
        let scene = try await scene()
        await scene.openDetails()
        // A terminal asked to take the keyboard a moment too late, as a change of workspace does.
        scene.lab.window.makeFirstResponder(scene.lab.terminal)
        await scene.lab.settle()
        await scene.lab.type("abc")
        #expect(scene.lab.terminal.typed.isEmpty)
        await scene.lab.pressEscape()
        #expect(!scene.showsDetails)
    }

    @Test func aViewThatKeepsTakingTheKeyboardIsNotFoughtWithoutEnd() async throws {
        let scene = try await scene()
        await scene.openDetails()
        scene.lab.terminal.insists = true
        scene.lab.window.makeFirstResponder(scene.lab.terminal)
        await scene.lab.settle(1)
        // The page took it back as often as it allows itself, then let it be.
        #expect(scene.lab.terminal.takeBacks == HubKeyboardHolderView.takeBackLimit)
        #expect(scene.lab.keyboard === scene.lab.terminal)
        scene.lab.terminal.insists = false
    }

    @Test func theHubsFieldKeepsTheKeyboardBesideThePage() async throws {
        let scene = try await scene()
        await scene.openDetails()
        // The person opens a conversation in the hub, which stays usable beside the page.
        let conversation = SessionLinkConversation(agents: Set(scene.team.members.map(\.panelID)))
        scene.navigation.personOpened(conversation)
        scene.model.hubConversations[scene.team.id] = conversation
        await scene.lab.settle()
        #expect(scene.lab.keyboardIsInAField)
        await scene.lab.type("hi")
        #expect(HubDrafts(model: scene.model, linkID: scene.team.id).text(in: conversation) == "hi")
        #expect(scene.showsDetails)

        // Dragging the hub's edge resizes the page: it does not take the keyboard for that.
        scene.model.linkPanelWidth -= 40
        await scene.lab.settle()
        #expect(scene.lab.keyboardIsInAField)
    }

    @Test func thePageTakesTheKeyboardNobodyHas() async throws {
        let scene = try await scene()
        await scene.openDetails()
        let conversation = SessionLinkConversation(agents: Set(scene.team.members.map(\.panelID)))
        scene.navigation.personOpened(conversation)
        scene.model.hubConversations[scene.team.id] = conversation
        await scene.lab.settle()
        // Back to the list: the field is gone, and no terminal can take the keyboard under
        // the page.
        scene.navigation.leftConversation()
        scene.model.hubConversations[scene.team.id] = nil
        // The page is in no hurry to take a keyboard nobody has: a field may be taking it.
        await scene.lab.settle(HubKeyboardHolderView.nobodyPatience + 0.2)
        #expect(scene.lab.keyboard is HubKeyboardHolderView)
        await scene.lab.pressEscape()
        #expect(!scene.showsDetails)
    }
}
}
