import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// The hub's rules for its pages and for who is owed the keyboard, as plain calls.
@MainActor
@Suite("Hub navigation")
struct HubNavigationTests {
    private let conversation = SessionLinkConversation(agents: [UUID(), UUID()])

    @Test func aConversationThePersonOpensIsOwedTheKeyboardUntilItsFieldTakesIt() {
        let navigation = HubNavigation()
        // Shown by the hub itself, a conversation is owed nothing.
        #expect(navigation.keyboardRequest == nil)
        navigation.personOpened(conversation)
        #expect(navigation.keyboardRequest == conversation.id)
        navigation.keyboardTaken()
        #expect(navigation.keyboardRequest == nil)
    }

    @Test func aPageHoldsTheKeyboardOnlyForAFieldThatHadIt() {
        let navigation = HubNavigation()
        navigation.fieldHasKeyboard = true
        navigation.show(.members)
        #expect(navigation.page == .members)
        #expect(navigation.pageHoldsKeyboard)

        // A terminal had the keyboard: the page leaves it there.
        let other = HubNavigation()
        other.show(.members)
        #expect(!other.pageHoldsKeyboard)
    }

    @Test func closingAPageOwesTheFieldTheKeyboardThePageStillHas() {
        let navigation = HubNavigation()
        navigation.fieldHasKeyboard = true
        navigation.show(.members)
        navigation.pageHasKeyboard = true
        navigation.closePage(over: conversation)
        #expect(navigation.page == nil)
        #expect(navigation.keyboardRequest == conversation.id)
        #expect(!navigation.pageHoldsKeyboard)
    }

    @Test func closingAPageOwesNothingOnceTheKeyboardLeftIt() {
        let navigation = HubNavigation()
        navigation.fieldHasKeyboard = true
        navigation.show(.members)
        navigation.pageHasKeyboard = true
        // The person opened a terminal from the page: the keyboard is theirs to place.
        navigation.pageHasKeyboard = false
        navigation.closePage(over: conversation)
        #expect(navigation.keyboardRequest == nil)

        // And a page that never held it owes nothing either.
        let other = HubNavigation()
        other.show(.members)
        other.closePage(over: conversation)
        #expect(other.keyboardRequest == nil)
    }

    @Test func aPageThatTakesAnothersPlaceKeepsWhatTheFirstTook() {
        let navigation = HubNavigation()
        navigation.fieldHasKeyboard = true
        navigation.show(.members)
        navigation.pageHasKeyboard = true
        // The field is covered and has the keyboard no more; the next page still holds it.
        navigation.fieldHasKeyboard = false
        navigation.show(.message(postID: "m1"))
        #expect(navigation.pageHoldsKeyboard)
        navigation.closePage(over: conversation)
        #expect(navigation.keyboardRequest == conversation.id)
    }

    @Test func leavingTheConversationOwesNothing() {
        let navigation = HubNavigation()
        navigation.personOpened(conversation)
        navigation.fieldHasKeyboard = true
        navigation.show(.members)
        navigation.leftConversation()
        #expect(navigation.page == nil)
        #expect(navigation.keyboardRequest == nil)
        #expect(!navigation.pageHoldsKeyboard)

        // Another conversation shown by something else closes the page and keeps what the
        // person asked for.
        navigation.personOpened(conversation)
        navigation.show(.members)
        navigation.conversationChanged()
        #expect(navigation.page == nil)
        #expect(navigation.keyboardRequest == conversation.id)
    }
}
