import AppKit
import CmuxTrace
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// Who has the keyboard in a team's hub, read from a window laid out as the app's is, with the
/// app's own rule at work (``AppKeyboardRule``): a view of the hub had the keyboard, then nobody,
/// and the terminal gets it back.
///
/// The window is never shown. What these cannot say is how the real terminals answer: that is
/// checked in the running app.
@MainActor
@Suite("Hub keyboard", .serialized, .enabled("Needs a screen: the hub is hosted in a window.") { await MainActor.run { !NSScreen.screens.isEmpty } })
struct HubKeyboardTests {
    // One at a time, the Details page's tests included (they are nested here for that): two
    // windows that settle together take turns on the main queue, and a keyboard that changes
    // hands in one instant on screen then takes several.

    /// A hub in the app's layout, with a team of two and its conversation.
    @MainActor
    private struct Scene {
        let test: HubTestWindow
        let team: SessionLink
        let conversation: SessionLinkConversation
        let navigation: HubNavigation
        let lab: HubKeyboardLab
        /// Whether the hub shows: the title bar's switch hides it.
        let hub: Switch

        /// The text in the conversation's field.
        var draft: String {
            HubDrafts(model: test.model, linkID: team.id).text(in: conversation)
        }

        /// Back to the list, as the conversation's own button does it.
        func backToList() {
            navigation.leftConversation()
            test.model.hubConversations[team.id] = nil
        }
    }

    /// Something a test turns off.
    @MainActor
    @Observable
    final class Switch {
        var isOn = true
    }

    /// What the app's SwiftUI tree draws around the hub: nothing, and the hub at the right
    /// edge while it shows.
    private struct Layout: View {
        let model: TraceSidebarModel
        let linkID: UUID
        let navigation: HubNavigation
        let hub: Switch
        let rule: AppKeyboardRule

        var body: some View {
            Color.clear.overlay(alignment: .trailing) {
                if hub.isOn {
                    StartupHub(model: model, linkID: linkID, navigation: navigation, focusTerminal: { _ in })
                        .background(HubAnchor(rule: rule))
                }
            }
            // As the app's own layer does when the hub stops being drawn.
            .onChange(of: hub.isOn) { shown, showing in
                if shown, !showing { rule.hubHidden() }
            }
        }
    }

    /// Lays out the hub on its list with the keyboard in the terminal, then shows a
    /// conversation.
    /// - Parameter personOpened: Whether the person opens the conversation themselves, as a
    ///   click on its row does; otherwise the hub shows it by itself.
    private func scene(personOpened: Bool) async throws -> Scene {
        let test = try HubTestWindow()
        let team = try test.link(["Alpha", "Bravo"])
        let conversation = SessionLinkConversation(agents: Set(team.members.map(\.panelID)))
        let navigation = HubNavigation()
        let hub = Switch()
        let model = test.model
        let lab = HubKeyboardLab(hubWidth: CGFloat(model.linkPanelWidth)) { rule in
            Layout(model: model, linkID: team.id, navigation: navigation, hub: hub, rule: rule)
        }
        lab.window.makeFirstResponder(lab.terminal)
        await lab.settle()
        if personOpened { navigation.personOpened(conversation) }
        model.hubConversations[team.id] = conversation
        await lab.settle()
        return Scene(test: test, team: team, conversation: conversation, navigation: navigation, lab: lab, hub: hub)
    }

    // MARK: The field

    @Test func theFieldOfAConversationThePersonOpenedHasTheKeyboard() async throws {
        let scene = try await scene(personOpened: true)
        #expect(scene.lab.keyboardIsInAField)
        // Served once: the hub does not ask again when the person clicks elsewhere.
        #expect(scene.navigation.keyboardRequest == nil)
        await scene.lab.type("hi")
        #expect(scene.draft == "hi")
        #expect(scene.lab.terminal.typed.isEmpty)
    }

    @Test func aConversationTheHubShowsByItselfLeavesTheKeyboardInTheTerminal() async throws {
        let scene = try await scene(personOpened: false)
        #expect(scene.lab.keyboard === scene.lab.terminal)
        await scene.lab.type("ls")
        #expect(scene.lab.terminal.typed == "ls")
        #expect(scene.draft.isEmpty)
    }

    @Test func goingBackToTheListGivesTheKeyboardBackToTheTerminal() async throws {
        let scene = try await scene(personOpened: true)
        scene.backToList()
        await scene.lab.settle()
        #expect(scene.lab.rule.returns == 1)
        #expect(scene.lab.keyboard === scene.lab.terminal)
    }

    @Test func hidingTheHubGivesTheKeyboardBackToTheTerminal() async throws {
        let scene = try await scene(personOpened: true)
        scene.hub.isOn = false
        await scene.lab.settle()
        #expect(scene.lab.rule.returns == 1)
        #expect(scene.lab.keyboard === scene.lab.terminal)
    }

    @Test func hidingTheHubGivesTheKeyboardNobodyHadToTheTerminal() async throws {
        // No view of the hub held it: a control reached with the keyboard holds it in
        // SwiftUI's own way, and the window says nothing when that ends.
        let scene = try await scene(personOpened: false)
        scene.lab.window.makeFirstResponder(nil)
        await scene.lab.settle()
        #expect(scene.lab.rule.returns == 0)
        scene.hub.isOn = false
        await scene.lab.settle()
        #expect(scene.lab.rule.returns == 1)
        #expect(scene.lab.keyboard === scene.lab.terminal)
    }

    @Test func inAWindowThatIsNotTheKeyOneTheTerminalIsGivenNothing() async throws {
        let scene = try await scene(personOpened: true)
        scene.lab.rule.isKeyWindow = { false }
        scene.backToList()
        await scene.lab.settle()
        #expect(scene.lab.rule.returns == 0)
        #expect(scene.lab.keyboard !== scene.lab.terminal)
        // Nor when the hub is hidden there.
        scene.hub.isOn = false
        await scene.lab.settle()
        #expect(scene.lab.rule.returns == 0)
        #expect(scene.lab.keyboard !== scene.lab.terminal)
    }

    // MARK: A page over the conversation

    @Test func aPageOverAConversationKeepsTheKeyboardInTheHub() async throws {
        let scene = try await scene(personOpened: true)
        scene.navigation.show(.members)
        await scene.lab.settle()
        // What is typed while the page shows does nothing: not in a terminal, not in the field.
        await scene.lab.type("abc")
        #expect(scene.lab.terminal.typed.isEmpty)
        #expect(scene.draft.isEmpty)
        #expect(scene.lab.rule.returns == 0)
        #expect(scene.lab.keyboard !== scene.lab.terminal)
    }

    @Test func aTerminalAskedToTakeTheKeyboardLeavesItToAPageThatHoldsIt() async throws {
        let scene = try await scene(personOpened: true)
        scene.navigation.show(.members)
        await scene.lab.settle()
        // The app asks its focused terminal to take the keyboard, as before Control-D.
        scene.lab.rule.terminalEnsuresFocus()
        await scene.lab.settle()
        #expect(scene.lab.keyboard is HubKeyboardHolderView)
        await scene.lab.type("abc")
        #expect(scene.lab.terminal.typed.isEmpty)
        // And the field still has it again after the page.
        scene.navigation.closePage(over: scene.conversation)
        await scene.lab.settle()
        #expect(scene.lab.keyboardIsInAField)
    }

    @Test func theFieldHasTheKeyboardAgainWhenThePageCloses() async throws {
        let scene = try await scene(personOpened: true)
        scene.navigation.show(.members)
        await scene.lab.settle()
        scene.navigation.closePage(over: scene.conversation)
        await scene.lab.settle()
        #expect(scene.lab.keyboardIsInAField)
        await scene.lab.type("ok")
        #expect(scene.draft == "ok")
        #expect(scene.lab.terminal.typed.isEmpty)
        // The terminal never had the keyboard in between.
        #expect(scene.lab.rule.returns == 0)
    }

    @Test func escapeLeavesAPageThatHoldsTheKeyboard() async throws {
        let scene = try await scene(personOpened: true)
        scene.navigation.show(.members)
        await scene.lab.settle()
        await scene.lab.pressEscape()
        #expect(scene.navigation.page == nil)
        #expect(scene.lab.keyboardIsInAField)
    }

    @Test func aPageOpenedWhileATerminalHadTheKeyboardLeavesItThere() async throws {
        let scene = try await scene(personOpened: false)
        scene.navigation.show(.members)
        await scene.lab.settle()
        await scene.lab.type("a")
        scene.navigation.closePage(over: scene.conversation)
        await scene.lab.settle()
        await scene.lab.type("b")
        #expect(scene.lab.terminal.typed == "ab")
        #expect(scene.lab.keyboard === scene.lab.terminal)
        #expect(scene.draft.isEmpty)
    }

    @Test func aTerminalOpenedFromAPageKeepsTheKeyboardWhenThePageCloses() async throws {
        let scene = try await scene(personOpened: true)
        scene.navigation.show(.members)
        await scene.lab.settle()
        // "Open terminal" on a member: the hub lets go of the keyboard and the app's terminal
        // takes it, as the app does it (a terminal alone leaves it to the page's text view).
        scene.lab.rule.terminalOpened()
        await scene.lab.settle()
        #expect(scene.lab.keyboard === scene.lab.terminal)
        scene.navigation.closePage(over: scene.conversation)
        await scene.lab.settle()
        #expect(scene.lab.keyboard === scene.lab.terminal)
        await scene.lab.type("x")
        #expect(scene.lab.terminal.typed == "x")
        #expect(scene.draft.isEmpty)
    }

    @Test func aTerminalOpenedWhileTheFieldHadTheKeyboardTakesIt() async throws {
        let scene = try await scene(personOpened: true)
        #expect(scene.lab.keyboardIsInAField)
        // "Open terminal" in the area above the conversation, the caret in the field.
        scene.lab.rule.terminalOpened()
        await scene.lab.settle()
        #expect(scene.lab.keyboard === scene.lab.terminal)
        await scene.lab.type("x")
        #expect(scene.lab.terminal.typed == "x")
        #expect(scene.draft.isEmpty)
        // Asked for, not given back by the rule.
        #expect(scene.lab.rule.returns == 0)
    }

    @Test func messageOnAMemberOfThePageOpensItsLineWithTheKeyboard() async throws {
        let scene = try await scene(personOpened: true)
        scene.navigation.show(.members)
        await scene.lab.settle()
        // "Message" on a member's row: the person opens that member's own line.
        let line = SessionLinkConversation(agents: [scene.team.members[0].panelID])
        scene.navigation.personOpened(line)
        scene.test.model.hubConversations[scene.team.id] = line
        await scene.lab.settle()
        #expect(scene.navigation.page == nil)
        #expect(scene.lab.keyboardIsInAField)
        await scene.lab.type("hi")
        #expect(HubDrafts(model: scene.test.model, linkID: scene.team.id).text(in: line) == "hi")
        #expect(scene.draft.isEmpty)
        #expect(scene.lab.terminal.typed.isEmpty)
    }

    @Test func hidingTheHubUnderAPageGivesTheKeyboardBackToTheTerminal() async throws {
        let scene = try await scene(personOpened: true)
        scene.navigation.show(.members)
        await scene.lab.settle()
        scene.hub.isOn = false
        await scene.lab.settle()
        #expect(scene.lab.rule.returns == 1)
        #expect(scene.lab.keyboard === scene.lab.terminal)
    }

    @Test func aMessageInfoPageHoldsTheKeyboardLikeTheMembersPage() async throws {
        let scene = try await scene(personOpened: true)
        HubDrafts(model: scene.test.model, linkID: scene.team.id).setText("status?", in: scene.conversation)
        #expect(HubDrafts(model: scene.test.model, linkID: scene.team.id).send(in: scene.conversation) == .submitted)
        await scene.lab.settle()
        let post = try #require(scene.test.model.links.link(scene.team.id)?.posts.first?.post)
        scene.navigation.show(.message(postID: post.id))
        await scene.lab.settle()
        await scene.lab.type("abc")
        #expect(scene.lab.terminal.typed.isEmpty)
        #expect(scene.draft.isEmpty)
        #expect(scene.lab.rule.returns == 0)
        scene.navigation.closePage(over: scene.conversation)
        await scene.lab.settle()
        #expect(scene.lab.keyboardIsInAField)
    }
}
