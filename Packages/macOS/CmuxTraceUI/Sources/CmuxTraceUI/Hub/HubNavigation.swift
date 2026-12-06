import CmuxTrace
import OSLog
import SwiftUI

/// Where the person is in a team's hub beyond what the window's model keeps: the team whose chat
/// shows when it is another than the hub's own, the page over the open conversation, and who is
/// owed the keyboard. Which conversation is open in each team and what is written in it live in
/// the window's model and outlast the hub; this lasts as long as the hub's view does.
///
/// Apart from the view so that its rules are plain calls: the hub's buttons make them, and so
/// do the tests, which open and close pages as the person would.
@MainActor
@Observable
final class HubNavigation {
    /// What covers the open conversation for a moment.
    private(set) var page: StartupHub.Page?
    /// The team whose conversation shows, when it is another than the hub's own; nil for the
    /// hub's own team. Opening a chat of another team in the list sets it; Back clears it.
    private(set) var shownTeam: UUID?
    /// The conversation whose field takes the keyboard as soon as it shows. Set only by what
    /// the person does (opening a conversation themselves, closing a page that held the
    /// keyboard for the field), never when the hub shows a conversation by itself (a workspace
    /// coming back, the hub shown again): the keyboard then stays where it was, in a terminal.
    private(set) var keyboardRequest: String?
    /// Whether the page shown holds the keyboard for the field under it.
    private(set) var pageHoldsKeyboard = false
    /// Whether the conversation's field has the keyboard, as the field last said. Not observed:
    /// it changes with a click and redraws nothing.
    @ObservationIgnored var fieldHasKeyboard = false
    /// Whether the keyboard is still with the page that holds it, as the page last said.
    @ObservationIgnored var pageHasKeyboard = false
    /// Whether the hub appeared already: the CEO's line opens by default once, at the first.
    @ObservationIgnored private var hasAppeared = false
    /// The `hub.open` interval of the conversation being opened, until its thread shows.
    @ObservationIgnored private var opening: OSSignpostIntervalState?
    private let signposts = HubSignposts()

    /// The person opened a conversation themselves: its field takes the keyboard, so what they
    /// type next goes to the message and not to a terminal.
    /// - Parameter team: The conversation's team when it is another than the hub's own.
    func personOpened(_ conversation: SessionLinkConversation, in team: UUID? = nil) {
        keyboardRequest = conversation.id
        page = nil
        pageHoldsKeyboard = false
        if shownTeam != team { shownTeam = team }
        if let opening { signposts.endOpen(opening) }
        opening = signposts.beginOpen()
    }

    /// The thread of the conversation opened last is on screen: its `hub.open` interval ends.
    func openEnded() {
        guard let opening else { return }
        signposts.endOpen(opening)
        self.opening = nil
    }

    /// Whether this is the hub's first appearance; true once only.
    func takeFirstAppearance() -> Bool {
        guard !hasAppeared else { return false }
        hasAppeared = true
        return true
    }

    /// The field took the keyboard it was owed.
    func keyboardTaken() {
        keyboardRequest = nil
    }

    /// Covers the open conversation with a page. The page holds the keyboard when the field
    /// under it had it, so that nothing typed meanwhile goes to a terminal: the field cannot
    /// keep it while it is covered, and the app gives a keyboard nobody has to the terminal.
    func show(_ page: StartupHub.Page) {
        // A page that takes another's place keeps what the first one took.
        if self.page == nil {
            pageHoldsKeyboard = fieldHasKeyboard
            pageHasKeyboard = false
        }
        self.page = page
    }

    /// Uncovers the conversation. Its field has the keyboard again when the page held it for
    /// the field and still has it: not when the person gave it to a terminal meanwhile.
    func closePage(over conversation: SessionLinkConversation) {
        if pageHoldsKeyboard, pageHasKeyboard { keyboardRequest = conversation.id }
        page = nil
        pageHoldsKeyboard = false
        pageHasKeyboard = false
    }

    /// The person went back to the list: no page, the keyboard is owed to nobody, and the list
    /// is the hub's own again.
    func leftConversation() {
        page = nil
        pageHoldsKeyboard = false
        keyboardRequest = nil
        if shownTeam != nil { shownTeam = nil }
    }

    /// Another conversation shows, whoever asked: a page belongs to the conversation it was
    /// opened from.
    func conversationChanged() {
        page = nil
        pageHoldsKeyboard = false
    }
}
