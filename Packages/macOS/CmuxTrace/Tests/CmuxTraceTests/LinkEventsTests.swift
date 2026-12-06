import Foundation
import Testing
@testable import CmuxTrace

/// What happened to a team, kept in its history for the hub alone: an event is never delivered,
/// never typed, never a post and never counted as unread.
@Suite("Team events")
struct LinkEventsTests {
    private let ceo = UUID()
    private let backend = UUID()
    private let review = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private let installed: Set<String> = ["claude-opus-5-5", "gpt-6-astra", "gpt-6.1-sol"]

    private func counter() -> () -> String {
        var next = 0
        return { next += 1; return "m\(next)" }
    }

    private func teamWithAHire(makeID: () -> String) throws -> SessionLink {
        var link = SessionLink(workspaceID: UUID(), members: [
            SessionLinkMember(panelID: ceo, sessionID: nil, provider: .claude, name: "CEO", role: ""),
            SessionLinkMember(panelID: backend, sessionID: nil, provider: .codex, name: "Backend", role: "", rank: .technicalLead),
        ], brief: "", createdAt: now)
        link.setCEO(ceo)
        link.setCTO(backend)
        link.log.removeAll()
        let hire = SessionLinkHire(name: "Review", rank: .technicalLead, provider: .codex, model: "gpt-6.1-sol", effort: "high", role: "Reviews.")
        _ = try link.scheduleHire(hire, by: ceo, requestID: "r-1", installedModels: installed, now: now)
        _ = try link.completeHire(requestID: "r-1", panelID: review, sessionID: nil, now: now, makeID: makeID) { _, reference in "AGENTS cmux #\(reference): intro" }
        return link
    }

    @Test func anEventIsNeverDeliveredNorTyped() throws {
        var link = try teamWithAHire(makeID: counter())
        _ = try link.send(from: ceo, to: "all", text: "Welcome.", now: now, makeID: counter())
        let event = try #require(link.events.first)
        // Everything the team has to type, for every terminal and for the person's own id.
        var typed: [SessionLinkMessage] = []
        for panel in link.members.map(\.panelID) + [SessionLink.ownerID] {
            while let next = link.nextDelivery(to: panel) {
                typed.append(next)
                let attempted = link.markAttempted(next.id, at: now)
                #expect(attempted)
                link.markSent(next.id, at: now)
            }
        }
        // "all" from the CEO reaches the ones in its line only (item 35): Backend, not its hire.
        #expect(typed.map(\.kind) == [.message, .introduction])
        #expect(!typed.contains { $0.id == event.id })
        // No delivery record changes it: there is nothing to attempt, submit or take back.
        let attempted = link.markAttempted(event.id, at: now)
        #expect(!attempted)
        link.markSent(event.id, at: now)
        #expect(link.events == [event])
        // Ending the team drops what waited; the event is history and stays as it is.
        link.end()
        #expect(link.events == [event])
    }

    @Test func anEventIsNoPostAndIsNeverUnread() throws {
        var link = try teamWithAHire(makeID: counter())
        #expect(link.posts.isEmpty)
        #expect(link.unreadForOwner == 0)
        // A message for the person counts, and it alone.
        _ = try link.send(from: ceo, to: SessionLink.ownerAddress, text: "Review joined.", now: now.addingTimeInterval(5), makeID: counter())
        #expect(link.unreadForOwner == 1)
        #expect(link.posts.map(\.post.text) == ["Review joined."])
        // The event belongs to no conversation's posts, the person's line with the hire included.
        #expect(!link.posts.contains { $0.post.id == link.events[0].postID })
    }

    @Test func anEventIsSavedAndReadBackAndAnOlderMessageReadsWithoutOne() throws {
        let events: [SessionLinkEvent] = [.hired(member: review, by: ceo), .dismissed(member: review, by: ceo), .dismissed(member: review, by: nil), .stepEnded(by: ceo)]
        for event in events {
            let message = SessionLinkMessage(id: "e1", kind: .event, from: nil, to: SessionLink.ownerID, text: "x", createdAt: now, state: .sent(at: now), event: event)
            let read = try JSONDecoder().decode(SessionLinkMessage.self, from: JSONEncoder().encode(message))
            #expect(read == message && read.event == event)
            // Renamed or rewritten, it is still that event.
        }
        let saved = try #require(String(data: JSONEncoder().encode(SessionLinkMessage(
            id: "e1", kind: .event, from: nil, to: SessionLink.ownerID, text: "x", createdAt: now, state: .sent(at: now), event: .hired(member: review, by: ceo)
        )), encoding: .utf8))
        #expect(saved.contains("\"kind\":\"event\""))
        #expect(saved.contains("\"hired\":{"))
        // A message of an earlier build has no event.
        let older = "{\"id\":\"a\",\"kind\":\"message\",\"from\":\"\(ceo.uuidString)\",\"to\":\"\(backend.uuidString)\",\"text\":\"t\",\"createdAt\":0,\"state\":{\"queued\":{}}}"
        #expect(try JSONDecoder().decode(SessionLinkMessage.self, from: Data(older.utf8)).event == nil)
    }

    @Test @MainActor func anEventIsKeptLikeASettledTextAndNeverAsSomethingUnread() throws {
        let ids = counter()
        var link = try teamWithAHire(makeID: ids)
        let event = try #require(link.events.first)
        // As many settled posts after it as are kept, less one: it is still among the newest.
        var date = now
        func settledPost(in link: inout SessionLink) throws {
            date = date.addingTimeInterval(1)
            let message = try link.send(from: backend, to: "CEO", text: "t", now: date, makeID: ids)[0]
            let attempted = link.markAttempted(message.id, at: date)
            #expect(attempted)
            link.markSent(message.id, at: date)
        }
        for _ in 0..<(TraceLinksModel.storedLogLimit - 1) { try settledPost(in: &link) }
        #expect(TraceLinksModel.stored(link).log.contains { $0.id == event.id })
        // One more, and it goes with the oldest: nothing holds it back as unread, although it is
        // addressed to the person and they read nothing.
        try settledPost(in: &link)
        let stored = TraceLinksModel.stored(link)
        #expect(!stored.log.contains { $0.id == event.id })
        #expect(link.ownerRead.isEmpty)
        // What is stored is what the rule says, events counted as the settled texts they are.
        #expect(Set(stored.log.map(\.postID)) == link.postsRetentionKeeps(limit: TraceLinksModel.storedLogLimit))
    }
}
