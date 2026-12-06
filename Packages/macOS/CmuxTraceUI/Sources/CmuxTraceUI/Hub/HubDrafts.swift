import CmuxTrace
import Foundation

/// What the person is writing in one team's hub, kept in the window's model and never in a view:
/// a draft survives going back to the list, hiding the hub, changing workspace and changing
/// team, and leaves the model only once its message was accepted.
@MainActor
struct HubDrafts {
    /// The window's model, which holds every draft by team then by conversation.
    let model: TraceSidebarModel
    /// The team whose hub this is.
    let linkID: UUID

    /// What the person wrote in a conversation and did not send yet; empty for nothing.
    func text(in conversation: SessionLinkConversation) -> String {
        model.hubDrafts[linkID]?[conversation.id] ?? ""
    }

    /// Keeps what the person wrote, as they wrote it. An emptied field leaves nothing behind.
    func setText(_ text: String, in conversation: SessionLinkConversation) {
        let before = self.text(in: conversation)
        guard text != before else { return }
        var drafts = model.hubDrafts[linkID] ?? [:]
        drafts[conversation.id] = text.isEmpty ? nil : text
        model.hubDrafts[linkID] = drafts.isEmpty ? nil : drafts
    }

    /// Sends the saved composer text to the conversation.
    /// Accepted, the field is cleared; refused or held, it stays as the person wrote it.
    func send(in conversation: SessionLinkConversation) -> HubSendResult {
        do {
            _ = try model.links.sendFromOwner(in: linkID, to: Array(conversation.agents), text: text(in: conversation))
        } catch {
            return .refused(error)
        }
        setText("", in: conversation)
        return .submitted
    }

}

/// What became of a message the person sent from a field.
enum HubSendResult: Equatable {
    /// Sent: the field is empty.
    case submitted
    /// Not sent, for that reason: the text stays.
    case refused(SessionLinkError)

}

/// Why the hub did not send what the person wrote, in one sentence written for them. Agents
/// read ``SessionLinkError/explanation`` for the same refusals in their terminals: those words
/// name commands and "your user", and are never shown here.
struct HubRefusal: Equatable {
    let error: SessionLinkError

    /// The sentence shown above the field.
    var sentence: String {
        switch error {
        case .notSaved:
            return String(localized: "trace.hub.refused.notSaved", defaultValue: "Not sent: the app could not save it.", bundle: .module)
        case .tooLong:
            return String.localizedStringWithFormat(
                String(localized: "trace.hub.refused.tooLong", defaultValue: "Too long to send: keep it under %lld characters, or put it in a file and send its path.", bundle: .module),
                Int64(SessionLink.maxMessageLength)
            )
        case .ended, .notLinked:
            return String(localized: "trace.hub.refused.ended", defaultValue: "Not sent: this team has ended.", bundle: .module)
        case .emptyMessage:
            return String(localized: "trace.hub.refused.empty", defaultValue: "There is nothing to send yet.", bundle: .module)
        case .unknownMember:
            return String(localized: "trace.hub.refused.nobodyLeft", defaultValue: "Not sent: nobody in this conversation is in the team any more.", bundle: .module)
        case .alreadyLeft:
            // Who left, in the words every refusal of a team has for the person.
            return String.localizedStringWithFormat(
                String(localized: "trace.hub.refused.because", defaultValue: "Not sent. %@", bundle: .module), HubErrorWords.sentence(for: error)
            )
        // Refusals of what members do among themselves, and of hiring: the hub's field cannot
        // cause them.
        case .toSelf, .invalidName, .duplicateName, .ownerThroughCEO, .refused,
             .mayNotHire, .modelNotAllowed, .modelNotInstalled, .alreadyHired, .outOfLine:
            return String(localized: "trace.hub.refused.other", defaultValue: "Not sent.", bundle: .module)
        }
    }
}

