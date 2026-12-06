import Foundation
import Testing
@testable import CmuxTrace

/// What is written of a link's history: whole posts, and always what is still open, what the
/// person has not read, and the person's latest message to each member.
@MainActor
@Suite("Stored history")
struct LinkRetentionTests {
    private let alpha = UUID()
    private let bravo = UUID()
    private let charlie = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private let limit = TraceLinksModel.storedLogLimit

    /// Three technical leads, so whichever is made CEO writes to the two it runs (the second
    /// lead's turn 56).
    private func link() -> SessionLink {
        SessionLink(workspaceID: UUID(), members: [
            SessionLinkMember(panelID: alpha, sessionID: nil, provider: .claude, name: "Alpha", role: "", rank: .technicalLead),
            SessionLinkMember(panelID: bravo, sessionID: nil, provider: .codex, name: "Bravo", role: "", supervisor: alpha, rank: .worker),
            SessionLinkMember(panelID: charlie, sessionID: nil, provider: .claude, name: "Charlie", role: "", supervisor: alpha, rank: .worker),
        ], brief: "", createdAt: now)
    }

    /// Builds saved historical posts without exercising today's message permissions.
    private func history(_ link: inout SessionLink, from: UUID?, to: [UUID], text: String, now: Date, makeID: () -> String) -> [SessionLinkMessage] {
        var messages: [SessionLinkMessage] = []
        for target in to {
            messages.append(SessionLinkMessage(id: makeID(), kind: from == nil ? .ownerMessage : .message, from: from,
                to: target, text: text, createdAt: now, state: target == SessionLink.ownerID ? .sent(at: now) : .queued,
                postID: messages.first?.id, audience: to))
        }
        link.log += messages
        return messages
    }

    private func counter() -> () -> String {
        var next = 0
        return { next += 1; return "m\(next)" }
    }

    /// Marks messages as sent.
    private func markSent(_ messages: [SessionLinkMessage], in link: inout SessionLink) {
        for message in messages {
            link.markSent(message.id, at: now)
        }
    }

    /// Adds more settled posts than are kept, from Alpha to Bravo: whatever is older and has
    /// no reason to stay is pushed out.
    private func fillWithSettledPosts(_ link: inout SessionLink, makeID: () -> String) throws {
        for _ in 0..<(limit + 20) {
            markSent(history(&link, from: alpha, to: [bravo], text: "done", now: now.addingTimeInterval(600), makeID: makeID), in: &link)
        }
    }

    @Test func settledPostsAreCountedNotTheirDeliveries() throws {
        var link = link()
        let ids = counter()
        // More broadcasts than are kept, each one post with two deliveries, all sent.
        var posts: [String] = []
        for _ in 0..<(limit + 10) {
            let sent = try link.send(from: alpha, to: "all", text: "status", now: now, makeID: ids)
            markSent(sent, in: &link)
            posts.append(sent[0].postID)
        }
        let stored = TraceLinksModel.stored(link)
        // The newest posts, each with both its deliveries; the ten oldest are gone whole.
        #expect(stored.posts.map(\.post.id) == Array(posts.suffix(limit)))
        #expect(stored.posts.allSatisfy { $0.post.deliveries.count == 2 })
        // Nothing else of the link changes, and what is kept is kept as it was, in its order.
        var expected = link
        expected.log = Array(link.log.suffix(2 * limit))
        #expect(stored == expected)
    }

    @Test func aPostWithADeliveryBeingTypedIsKeptWhole() throws {
        var link = link()
        let ids = counter()
        // An old broadcast: one delivery is being typed, the other was sent.
        let typing = try link.send(from: alpha, to: "all", text: "one", now: now, makeID: ids)
        link.markAttempted(typing[0].id, at: now)
        markSent([typing[1]], in: &link)
        try fillWithSettledPosts(&link, makeID: ids)

        let stored = TraceLinksModel.stored(link)
        #expect(stored.log.filter { $0.postID == typing[0].postID }.map(\.id) == typing.map(\.id))
        // It comes on top of the settled posts kept, not in their place.
        #expect(stored.log.count == 2 + limit)
        #expect(stored.posts.first?.conversation.agents == [alpha, bravo, charlie])
    }

    @Test func whatThePersonHasNotReadIsKeptWhateverItsAge() throws {
        var link = link()
        let ids = counter()
        // Two members wrote to the person long ago. They read Bravo's line since, not Charlie's,
        // and Bravo wrote once more after that.
        let read = history(&link, from: bravo, to: [SessionLink.ownerID], text: "Tests pass.", now: now, makeID: ids)[0]
        let unread = history(&link, from: charlie, to: [SessionLink.ownerID], text: "Blocked: no database access.", now: now, makeID: ids)[0]
        link.markRead(SessionLinkConversation(agents: [bravo]), at: now.addingTimeInterval(60))
        let later = history(&link, from: bravo, to: [SessionLink.ownerID], text: "Deployed.", now: now.addingTimeInterval(120), makeID: ids)[0]
        try fillWithSettledPosts(&link, makeID: ids)
        #expect(link.unreadForOwner == 2)

        let stored = TraceLinksModel.stored(link)
        #expect(stored.log.contains(unread))
        #expect(stored.log.contains(later))
        // What they read is history like any other post.
        #expect(!stored.log.contains { $0.id == read.id })
        #expect(stored.unreadForOwner == 2)
        #expect(stored.log.count == 2 + limit)
    }

    @Test func thePersonsLatestMessageToEachMemberIsKeptWhateverItsAge() throws {
        var link = link()
        let ids = counter()
        link.setCEO(alpha)
        // Long ago the person wrote to Bravo, then to Charlie, then to Bravo and Alpha together.
        let early = history(&link, from: nil, to: [bravo], text: "Status?", now: now, makeID: ids)
        let toCharlie = history(&link, from: nil, to: [charlie], text: "And you?", now: now.addingTimeInterval(30), makeID: ids)
        let together = history(&link, from: nil, to: [alpha, bravo], text: "Use ISO dates.", now: now.addingTimeInterval(60), makeID: ids)
        markSent(early + toCharlie + together, in: &link)
        try fillWithSettledPosts(&link, makeID: ids)

        let stored = TraceLinksModel.stored(link)
        // Each member's latest stays, as a whole post; what the person wrote to Bravo before goes.
        #expect(stored.log.filter(\.isFromOwner).map(\.id) == (toCharlie + together).map(\.id))
        #expect(stored.log.count == 3 + limit)

        // His latest message to each member is kept, so after a relaunch the member he wrote to
        // may still answer him, as the CEO always may.
        var relaunched = stored
        #expect(try relaunched.send(from: alpha, to: "@owner", text: "Tests pass.", now: now, makeID: ids).count == 1)
        #expect(try relaunched.send(from: charlie, to: "@owner", text: "Done.", now: now, makeID: ids).count == 1)
    }

    @Test func aPostStaysWholeEvenWhenItsMessagesDoNotFollowEachOther() throws {
        var link = link()
        let ids = counter()
        // No send makes such a log; a file edited by hand could. One delivery of a send to
        // everyone sits at the start, the other after more settled posts than are kept.
        let apart = try link.send(from: alpha, to: "all", text: "status", now: now, makeID: ids)
        markSent(apart, in: &link)
        let late = link.log.removeLast()
        try fillWithSettledPosts(&link, makeID: ids)
        link.log.append(late)

        let stored = TraceLinksModel.stored(link)
        // Its late message is among the newest posts, so the early one stays with it.
        #expect(stored.log.filter { $0.postID == apart[0].postID }.map(\.id) == apart.map(\.id))
        #expect(stored.posts.first?.conversation.agents == [alpha, bravo, charlie])
        #expect(stored.posts.first?.post.deliveries.count == 2)
    }

    // MARK: Any history

    /// Leaves one delivery at a point picked at random: waiting, being typed, or sent.
    private func settle(_ message: SessionLinkMessage, in link: inout SessionLink, using generator: inout SeededGenerator) {
        // Most deliveries are sent: a history where every post has one still open prunes nothing.
        switch Int.random(in: 0..<40, using: &generator) {
        case 0:
            break
        case 1, 5, 6:
            link.markAttempted(message.id, at: now)
        default:
            markSent([message], in: &link)
        }
    }

    /// A team's history made at random: sends to one member and to everyone, what the person
    /// writes, what members write to the person, reports, a CEO that changes, and the person
    /// reading now and then.
    private func randomHistory(seed: UInt64) throws -> SessionLink {
        var generator = SeededGenerator(seed: seed)
        var link = link()
        let ids = counter()
        let agents = [alpha, bravo, charlie]
        
        // In half of the histories the person hardly ever writes: only then is their latest
        // message to a member older than everything else that is kept.
        let personIsQuiet = Bool.random(using: &generator)
        for step in 0..<Int.random(in: 0...650, using: &generator) {
            let date = now.addingTimeInterval(Double(step))
            let sender = Int.random(in: 0..<3, using: &generator)
            // Reports, a change of CEO and the person reading are rare, as in a team at work:
            // only then does an old report or an old unread post outlive what follows it.
            switch Int.random(in: 0..<48, using: &generator) {
            case 0..<8:
                // Saved history may include recipients allowed by an earlier build.
                for message in history(&link, from: agents[sender], to: agents.filter { $0 != agents[sender] }, text: "status", now: date, makeID: ids) {
                    settle(message, in: &link, using: &generator)
                }
            case 8..<16:
                if personIsQuiet, Int.random(in: 0..<50, using: &generator) != 0 { continue }
                let recipients = agents.filter { _ in Bool.random(using: &generator) }
                guard !recipients.isEmpty else { continue }
                for message in history(&link, from: nil, to: recipients, text: "note", now: date, makeID: ids) {
                    settle(message, in: &link, using: &generator)
                }
            case 16..<20:
                // Refused when a CEO stands between this member and the person: then nothing is sent.
                _ = try? link.send(from: agents[sender], to: "@owner", text: "for you", now: date, makeID: ids)
            case 20:
                // The CEO tells the person, in plain words (wave M: no reports).
                if let ceo = link.ceo {
                    _ = try? link.send(from: ceo, to: "@owner", text: "Step \(step) done.", now: date, makeID: ids)
                }
            case 21:
                link.setCEO(Bool.random(using: &generator) ? agents[sender] : nil)
            case 22:
                let read = agents.filter { _ in Bool.random(using: &generator) }
                link.markRead(SessionLinkConversation(agents: Set(read)), at: date)
            default:
                let recipient = (sender + Int.random(in: 1...2, using: &generator)) % 3
                // Retention must preserve historical routes, including retired ones.
                for message in history(&link, from: agents[sender], to: [agents[recipient]], text: "work", now: date, makeID: ids) {
                    settle(message, in: &link, using: &generator)
                }
            }
        }
        return link
    }

    @Test func whateverTheHistoryPostsStayWholeAndWhatMustStayStays() throws {
        // How many histories lost something, and how many kept an old post for a reason:
        // the checks below mean little if neither ever happens.
        var pruned = 0
        var rescued = 0
        var rescuedForTheRightToWrite = 0
        for seed in UInt64(1)...40 {
            let link = try randomHistory(seed: seed)
            let stored = TraceLinksModel.stored(link)
            let kept = Set(stored.log.map(\.postID))

            // Exactly the posts the rule keeps, the rule being written a second, plain way.
            #expect(kept == link.postsRetentionKeeps(limit: limit), "seed \(seed)")
            // Only messages go, never a part of the link, and what stays is as it was, in order.
            var expected = link
            expected.log = link.log.filter { kept.contains($0.postID) }
            #expect(stored == expected, "seed \(seed)")
            // So a post is whole, in the conversation it had, with every delivery it had.
            let before = link.posts.filter { kept.contains($0.post.id) }
            #expect(stored.posts.map(\.conversation) == before.map(\.conversation), "seed \(seed)")
            #expect(stored.posts.map(\.post) == before.map(\.post), "seed \(seed)")
            // And what the hub shows of it is the same: what is unread, where the team stands.
            #expect(stored.unreadPostsForOwner == link.unreadPostsForOwner, "seed \(seed)")

            // What this history exercised: settled posts older than the newest ones, kept for
            // a reason, among them the person's latest message to a member.
            let open = Set(link.log.filter { $0.isUnresolved }.map(\.postID))
            var seen: Set<String> = []
            let settled = link.log.map(\.postID).filter { !open.contains($0) && seen.insert($0).inserted }
            let oldAndKept = Set(settled.dropLast(limit)).intersection(kept)
            var latestFromThePerson: Set<String> = []
            for agent in link.members.map(\.panelID) {
                if let latest = link.log.last(where: { $0.isFromOwner && $0.to == agent }) { latestFromThePerson.insert(latest.postID) }
            }
            if stored.log.count < link.log.count { pruned += 1 }
            if !oldAndKept.isEmpty { rescued += 1 }
            if !oldAndKept.intersection(latestFromThePerson).isEmpty { rescuedForTheRightToWrite += 1 }
        }
        #expect(pruned >= 15)
        #expect(rescued >= 10)
        #expect(rescuedForTheRightToWrite >= 2)
    }
}
