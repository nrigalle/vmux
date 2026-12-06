import Foundation
import Testing
@testable import CmuxTrace

/// What the hub shows of a link: posts gathered into conversations, the person's own messages
/// both ways, and the CEO's line.
@Suite("Link conversations")
struct SessionLinkConversationTests {
    private let alpha = UUID()
    private let bravo = UUID()
    private let charlie = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    private func link() -> SessionLink {
        var team = SessionLink(workspaceID: UUID(), members: [
            SessionLinkMember(panelID: alpha, sessionID: nil, provider: .claude, name: "Alpha", role: ""),
            SessionLinkMember(panelID: bravo, sessionID: nil, provider: .codex, name: "Bravo", role: ""),
            SessionLinkMember(panelID: charlie, sessionID: nil, provider: .claude, name: "Charlie", role: ""),
        ], brief: "", createdAt: now)
        team.setCEO(bravo)
        team.setCTO(alpha)
        team.members[2].rank = .technicalLead
        return team
    }

    private func counter() -> () -> String {
        var next = 0
        return { next += 1; return "m\(next)" }
    }

    @Test func aSendToEveryoneIsOnePostWithOneDeliveryEach() throws {
        var link = link()
        let sent = try link.send(from: alpha, to: "all", text: "Plan is in docs/plan.md", now: now, makeID: counter())
        #expect(sent.count == 2)
        #expect(Set(sent.map(\.postID)).count == 1)
        #expect(Set(sent.map(\.id)).count == 2)
        let posts = link.posts
        #expect(posts.count == 1)
        #expect(posts[0].conversation.agents == [alpha, bravo, charlie])
        #expect(posts[0].post.author == .member(alpha))
        #expect(posts[0].post.deliveries.map(\.to) == [bravo, charlie])
        #expect(!posts[0].post.isToOwner)
        #expect(link.otherRecipients(of: sent[0]).map(\.name) == ["Charlie"])
    }

    @Test func aMessageToThePersonLandsInTheirLineWithThatMemberAndIsTypedNowhere() throws {
        var link = link()
        let sent = try link.send(from: bravo, to: " @Owner ", text: "Blocked: no database access.", now: now, makeID: counter())
        #expect(sent.count == 1)
        #expect(sent[0].isToOwner)
        #expect(sent[0].state == .sent(at: now))
        #expect(link.members.allSatisfy { link.nextDelivery(to: $0.panelID) == nil })
        let posts = link.posts
        #expect(posts[0].conversation.agents == [bravo])
        #expect(posts[0].post.isToOwner)
        #expect(posts[0].post.deliveries.isEmpty)
    }

    @Test func thePersonsMessageRefusesNobodyAnEmptyTextAndAnEndedLink() throws {
        var link = link()
        #expect(throws: SessionLinkError.emptyMessage) { try link.sendFromOwner(to: [alpha], text: "  ", now: now, makeID: counter()) }
        #expect(throws: SessionLinkError.self) { try link.sendFromOwner(to: [UUID()], text: "Hi", now: now, makeID: counter()) }
        link.end()
        #expect(throws: SessionLinkError.ended) { try link.sendFromOwner(to: [alpha], text: "Hi", now: now, makeID: counter()) }
    }

    @Test func aConversationIsItsAgentsWhateverTheirOrder() {
        #expect(SessionLinkConversation(agents: [alpha, bravo]).id == SessionLinkConversation(agents: [bravo, alpha]).id)
        #expect(SessionLinkConversation(agents: [alpha]).id != SessionLinkConversation(agents: [bravo]).id)
    }

    // MARK: Found in review, 5 Oct 2026 (second pass)

    @Test func aPostKeepsItsAudienceWhenSomeOfItsDeliveriesAreNoLongerStored() throws {
        var link = link()
        let ids = counter()
        let sent = try link.send(from: alpha, to: "all", text: "Plan is in docs/plan.md", now: now, makeID: ids)
        // Only one of the two deliveries is still in the log, as after a long run's pruning.
        link.log.removeAll { $0.id == sent[1].id }
        let post = try #require(link.posts.first)
        #expect(post.conversation.agents == [alpha, bravo, charlie])
        // What is typed for the survivor still says who else got it.
        #expect(link.otherRecipients(of: sent[0]).map(\.name) == ["Charlie"])
    }

    @MainActor
    @Test func wholePostsAreKeptOrDroppedTogether() throws {
        var link = link()
        let ids = counter()
        // An old broadcast with one delivery still open, then more settled posts than are kept.
        let old = try link.send(from: alpha, to: "all", text: "old", now: now, makeID: ids)
        link.markSent(old[0].id, at: now)
        for _ in 0..<(TraceLinksModel.storedLogLimit + 20) {
            let message = try link.send(from: alpha, to: "Bravo", text: "done", now: now, makeID: ids)[0]
            link.markSent(message.id, at: now)
        }
        let stored = TraceLinksModel.stored(link)
        // The open delivery keeps its settled sibling with it.
        #expect(stored.log.filter { $0.postID == old[0].postID }.count == 2)
        #expect(stored.posts.first?.conversation.agents == [alpha, bravo, charlie])
    }

    @Test func anAttemptKeepsTheExactTextThatWasTyped() throws {
        var link = link()
        let sent = try link.send(from: alpha, to: "all", text: "hello", now: now, makeID: counter())
        let typed = "AGENTS Alpha #\(sent[0].id): [all] hello"
        let attempted = link.markAttempted(sent[0].id, at: now, typedText: typed)
        #expect(attempted)
        #expect(link.log[0].typedText == typed)
        let again = try JSONDecoder().decode(SessionLink.self, from: JSONEncoder().encode(link))
        #expect(again.log[0].typedText == typed)
    }
}
