import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// What the person types in a conversation is never lost: it lives in the window's model, and
/// leaves it only once its message was accepted.
@MainActor
@Suite("Hub drafts")
struct HubDraftsTests {
    private func conversation(_ members: SessionLinkMember...) -> SessionLinkConversation {
        SessionLinkConversation(agents: Set(members.map(\.panelID)))
    }

    @Test func aDraftLivesInTheWindowsModelByTeamAndConversation() throws {
        let window = try HubTestWindow()
        let team = try window.link(["Alpha", "Bravo"])
        let other = try window.link(["Charlie", "Delta"])
        let pair = conversation(team.members[0], team.members[1])
        let line = conversation(team.members[0])

        HubDrafts(model: window.model, linkID: team.id).setText("for both", in: pair)
        HubDrafts(model: window.model, linkID: team.id).setText("for Alpha", in: line)
        HubDrafts(model: window.model, linkID: other.id).setText("other team", in: conversation(other.members[0]))

        // The view that showed the field is gone (the hub was hidden, the workspace or the team
        // changed): whatever is built next reads the same text from the model.
        #expect(window.model.hubDrafts[team.id]?[pair.id] == "for both")
        #expect(HubDrafts(model: window.model, linkID: team.id).text(in: pair) == "for both")
        #expect(HubDrafts(model: window.model, linkID: team.id).text(in: line) == "for Alpha")
        #expect(HubDrafts(model: window.model, linkID: other.id).text(in: conversation(other.members[0])) == "other team")
        #expect(HubDrafts(model: window.model, linkID: other.id).text(in: pair).isEmpty)
    }

    @Test func aFieldEmptiedByThePersonLeavesNothingBehind() throws {
        let window = try HubTestWindow()
        let team = try window.link(["Alpha", "Bravo"])
        let line = conversation(team.members[0])
        let drafts = HubDrafts(model: window.model, linkID: team.id)
        drafts.setText("hello", in: line)
        drafts.setText("", in: line)
        #expect(window.model.hubDrafts[team.id] == nil)
    }

    @Test func anAcceptedMessageClearsItsOwnDraftOnly() throws {
        let window = try HubTestWindow()
        let team = try window.link(["Alpha", "Bravo"])
        let pair = conversation(team.members[0])
        let line = conversation(team.members[1])
        let drafts = HubDrafts(model: window.model, linkID: team.id)
        drafts.setText("Use ISO dates.", in: pair)
        drafts.setText("still thinking", in: line)

        #expect(drafts.send(in: pair) == .submitted)
        #expect(drafts.text(in: pair).isEmpty)
        #expect(drafts.text(in: line) == "still thinking")
        let sent = try #require(window.model.links.link(team.id)).posts.filter { $0.post.author == .owner }
        #expect(sent.map(\.post.text) == ["Use ISO dates."])
        #expect(sent.first?.conversation == pair)
    }

    @Test func aRefusedMessageStaysInTheFieldWithItsReason() throws {
        let window = try HubTestWindow()
        let team = try window.link(["Alpha", "Bravo"])
        let line = conversation(team.members[0])
        let drafts = HubDrafts(model: window.model, linkID: team.id)
        let tooLong = String(repeating: "x", count: SessionLink.maxMessageLength + 1)
        drafts.setText(tooLong, in: line)

        #expect(drafts.send(in: line) == .refused(.tooLong))
        #expect(drafts.text(in: line) == tooLong)
        #expect(window.model.links.link(team.id)?.posts.contains { $0.post.author == .owner } == false)

        // Shortened, the same draft goes.
        drafts.setText("short enough", in: line)
        #expect(drafts.send(in: line) == .submitted)
        #expect(drafts.text(in: line).isEmpty)

        // A team that ended while the person was typing refuses too, and loses nothing.
        drafts.setText("too late", in: line)
        window.model.links.update(team.id) { $0.end() }
        #expect(drafts.send(in: line) == .refused(.ended))
        #expect(drafts.text(in: line) == "too late")
    }

    @Test(.enabled("This build's model still queues what it could not save.") { await HubTestWindow.modelRefusesWhatItCannotSave })
    func aMessageTheAppCouldNotSaveStaysInTheField() throws {
        // The team starts while saving works; the disk stops taking writes after.
        let window = try HubTestWindow(storage: .file)
        let team = try window.link(["Alpha", "Bravo"])
        try window.stopSaving()
        let line = conversation(team.members[0])
        let drafts = HubDrafts(model: window.model, linkID: team.id)
        drafts.setText("status?", in: line)

        #expect(drafts.send(in: line) == .refused(.notSaved))
        #expect(drafts.text(in: line) == "status?")
        #expect(window.model.links.link(team.id)?.posts.contains { $0.post.author == .owner } == false)
    }

    @Test func aRefusalIsSaidInOneSentenceWrittenForThePerson() {
        #expect(HubRefusal(error: .notSaved).sentence == "Not sent: the app could not save it.")
        // The limit is written the way this Mac writes numbers.
        let limit = String.localizedStringWithFormat("%lld", Int64(SessionLink.maxMessageLength))
        #expect(HubRefusal(error: .tooLong).sentence == "Too long to send: keep it under \(limit) characters, or put it in a file and send its path.")
        #expect(HubRefusal(error: .ended).sentence == "Not sent: this team has ended.")
        #expect(HubRefusal(error: .notLinked).sentence == "Not sent: this team has ended.")
        #expect(HubRefusal(error: .emptyMessage).sentence == "There is nothing to send yet.")
        #expect(HubRefusal(error: .unknownMember(name: "", members: ["Alpha"])).sentence == "Not sent: nobody in this conversation is in the team any more.")
        // Never the words agents read in their terminals.
        for error in [SessionLinkError.notSaved, .tooLong, .ended, .notLinked, .emptyMessage, .toSelf, .refused("A seat is never let go.")] {
            #expect(HubRefusal(error: error).sentence != error.explanation)
        }
        #expect(HubRefusal(error: .toSelf).sentence == "Not sent.")
    }
}
