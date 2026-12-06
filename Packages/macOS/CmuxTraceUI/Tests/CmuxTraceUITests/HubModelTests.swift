import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// What the hub shows of a team: its chat list and each conversation as it is read.
@Suite("Hub")
struct HubModelTests {
    private let alpha = UUID()
    private let bravo = UUID()
    private let charlie = UUID()
    private let start = Date(timeIntervalSince1970: 1_900_000_000)

    private func link() -> SessionLink {
        var link = SessionLink(workspaceID: UUID(), members: [
            SessionLinkMember(panelID: alpha, sessionID: nil, provider: .claude, name: "Alpha", role: "", rank: .ceo),
            SessionLinkMember(panelID: bravo, sessionID: nil, provider: .codex, name: "Bravo", role: "", rank: .cto),
            SessionLinkMember(panelID: charlie, sessionID: nil, provider: .claude, name: "Charlie", role: "", rank: .technicalLead),
        ], brief: "", createdAt: start)
        link.setCEO(alpha)
        link.setCTO(bravo)
        return link
    }

    private func counter() -> () -> String {
        var next = 0
        return { next += 1; return "m\(next)" }
    }

    @Test func theWholeTeamsConversationIsMarkedAsEveryone() throws {
        var link = link()
        let ids = counter()
        link.log.append(SessionLinkMessage(id: ids(), kind: .message, from: alpha, to: bravo, text: "to all", createdAt: start, audience: [bravo, charlie]))
        _ = try link.send(from: alpha, to: "Bravo", text: "to one", now: start.addingTimeInterval(5), makeID: ids)
        let home = HubHome(link: link, chat: SessionLinkChat(link: link))
        let everyone = try #require(home.conversations.first { $0.title == "Everyone" })
        #expect(everyone.isEveryone)
        #expect(everyone.members.count == 3)
        #expect(home.conversations.first { $0.title == "Alpha, Bravo" }?.isEveryone == false)
    }

    @Test func aLongSendersNameLeavesRoomForItsMessageInAPreview() {
        #expect(HubConversationSummary.previewName("Backend") == "Backend")
        #expect(HubConversationSummary.previewName("Exactly sixteen!") == "Exactly sixteen!")
        #expect(HubConversationSummary.previewName("Chief executive of the billing programme") == "Chief executive…")
        #expect(HubConversationSummary.previewName("Review-and-release-coordination-2026-Q4") == "Review-and-relea…")
    }

    @Test func aTeamOfTwoHasNoEveryone() throws {
        var link = SessionLink(workspaceID: UUID(), members: Array(link().members.prefix(2)), brief: "", createdAt: start)
        link.setCEO(alpha)
        link.setCTO(bravo)
        _ = try link.send(from: alpha, to: "all", text: "hello", now: start, makeID: counter())
        #expect(HubHome(link: link, chat: SessionLinkChat(link: link)).conversations.map(\.title) == ["Alpha, Bravo"])
    }

    /// What a transcript row reads as, for comparing shapes.
    private func shape(_ transcript: HubTranscript, calendar: Calendar) -> [String] {
        transcript.items.map { item in
            switch item {
            case .day: "day"
            case .joined: "joined"
            case let .notice(notice): notice.words
            case let .message(message): message.post.text + ":" + message.position.rawValue
            }
        }
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    @Test func aTranscriptGroupsPostsByAuthorAndSaysWhenThePersonJoins() throws {
        var link = link()
        let ids = counter()
        _ = try link.send(from: alpha, to: "Bravo", text: "one", now: start, makeID: ids)
        _ = try link.send(from: alpha, to: "Bravo", text: "two", now: start.addingTimeInterval(30), makeID: ids)
        _ = try link.send(from: bravo, to: "Alpha", text: "three", now: start.addingTimeInterval(40), makeID: ids)
        link.log.append(SessionLinkMessage(id: ids(), kind: .ownerMessage, from: nil, to: alpha, text: "four", createdAt: start.addingTimeInterval(50), audience: [alpha, bravo]))
        _ = try link.send(from: alpha, to: "Bravo", text: "five", now: start.addingTimeInterval(50 + HubTranscript.groupGap + 1), makeID: ids)
        let posts = link.posts.map(\.post)
        let transcript = HubTranscript(posts: posts, agentCount: 2, calendar: utc)
        #expect(shape(transcript, calendar: utc) == ["day", "one:first", "two:last", "three:single", "joined", "four:single", "five:single"])

        // In their own line with one agent the person does not "join" anything.
        let line = HubTranscript(posts: posts, agentCount: 1, calendar: utc)
        #expect(!line.items.contains { if case .joined = $0 { true } else { false } })
    }

    @Test func eachDayOpensWithItsChipAndEndsTheGroupBeforeIt() throws {
        var link = link()
        let ids = counter()
        // Three posts by Alpha late one day, two more early the next.
        let late = utc.startOfDay(for: start).addingTimeInterval(86_400 - 120)
        for index in 0..<3 {
            _ = try link.send(from: alpha, to: "Bravo", text: "a\(index)", now: late.addingTimeInterval(Double(index) * 30), makeID: ids)
        }
        for index in 3..<5 {
            _ = try link.send(from: alpha, to: "Bravo", text: "a\(index)", now: late.addingTimeInterval(120 + Double(index)), makeID: ids)
        }
        let transcript = HubTranscript(posts: link.posts.map(\.post), agentCount: 2, calendar: utc)
        #expect(shape(transcript, calendar: utc) == ["day", "a0:first", "a1:middle", "a2:last", "day", "a3:first", "a4:last"])
    }

    /// Plan point 6: no page and no cap. A member that writes twenty thousand times in a row
    /// makes one row per post, which a lazy stack builds only in sight.
    @Test func aLongGroupIsOneRowPerPost() {
        var link = link()
        // Put straight into the log: sent one by one, each would be checked against all before it.
        link.log = (0..<20_000).map { index in
            SessionLinkMessage(
                id: "m\(index)", kind: .message, from: alpha, to: bravo, text: "post \(index)",
                createdAt: start.addingTimeInterval(Double(index) / 100), state: .sent(at: start), audience: [bravo]
            )
        }
        let posts = link.posts.map(\.post)
        let transcript = HubTranscript(posts: posts, agentCount: 2, calendar: utc)
        #expect(transcript.posts.count == 20_000)
        #expect(transcript.items.count == 20_001)
        #expect(transcript.items.first == .day(utc.startOfDay(for: start)))
        guard case let .message(first)? = transcript.items.dropFirst().first, case let .message(last)? = transcript.items.last else {
            Issue.record("The transcript does not hold its posts.")
            return
        }
        #expect(first.position == .first)
        #expect(last.position == .last)
        #expect(last.post.id == "m19999")
    }

    @Test func aPageShowsTheLatestPostsUnderTheirDayAndCountsPostsNotGroups() throws {
        var link = link()
        let ids = counter()
        // Three posts on one day, four on the next: the two agents answer each other.
        let nextDay = start.addingTimeInterval(86_400)
        for (index, text) in ["one", "two", "three"].enumerated() {
            _ = try link.send(from: index % 2 == 0 ? alpha : bravo, to: index % 2 == 0 ? "Bravo" : "Alpha", text: text, now: start.addingTimeInterval(Double(index) * 60), makeID: ids)
        }
        for (index, text) in ["four", "five", "six", "seven"].enumerated() {
            _ = try link.send(from: index % 2 == 0 ? bravo : alpha, to: index % 2 == 0 ? "Alpha" : "Bravo", text: text, now: nextDay.addingTimeInterval(Double(index) * 60), makeID: ids)
        }
        let posts = link.posts.map(\.post)
        func page(_ count: Int) -> HubTranscript {
            HubTranscript.tail(of: posts, count: count, agentCount: 2, calendar: utc)
        }
        // Short enough, it shows whole.
        #expect(page(7) == HubTranscript(posts: posts, agentCount: 2, calendar: utc))
        #expect(!page(200).hasEarlier)
        // Cut inside a day, the part shown still says which day it is.
        #expect(shape(page(2), calendar: utc) == ["day", "six:single", "seven:single"])
        #expect(page(2).hasEarlier)
        // Cut in the day before, that day heads the part shown.
        #expect(shape(page(5), calendar: utc) == ["day", "three:single", "day", "four:single", "five:single", "six:single", "seven:single"])
        #expect(page(2).posts.first?.id == posts[5].id)

        // One member writes 20,000 times in a row: one group, and a page of it is a page.
        link.log = (0..<20_000).map { index in
            SessionLinkMessage(
                id: "m\(index)", kind: .message, from: alpha, to: bravo, text: "post \(index)",
                createdAt: start.addingTimeInterval(Double(index) / 100), state: .sent(at: start), audience: [bravo]
            )
        }
        let long = HubTranscript.tail(of: link.posts.map(\.post), count: HubTranscript.pageSize, agentCount: 2, calendar: utc)
        #expect(long.posts.count == HubTranscript.pageSize)
        #expect(long.items.count == HubTranscript.pageSize + 1)
        #expect(long.hasEarlier)
    }

    @Test func thePersonsJoiningIsSaidWhereItHappenedEvenUnderACut() throws {
        var link = link()
        let ids = counter()
        _ = try link.send(from: alpha, to: "Bravo", text: "one", now: start, makeID: ids)
        _ = try link.send(from: bravo, to: "Alpha", text: "two", now: start.addingTimeInterval(10), makeID: ids)
        link.log.append(SessionLinkMessage(id: ids(), kind: .ownerMessage, from: nil, to: alpha, text: "three", createdAt: start.addingTimeInterval(20), audience: [alpha, bravo]))
        _ = try link.send(from: alpha, to: "Bravo", text: "four", now: start.addingTimeInterval(30), makeID: ids)
        link.log.append(SessionLinkMessage(id: ids(), kind: .ownerMessage, from: nil, to: alpha, text: "five", createdAt: start.addingTimeInterval(40), audience: [alpha, bravo]))
        let posts = link.posts.map(\.post)
        func page(_ count: Int) -> [String] {
            shape(HubTranscript.tail(of: posts, count: count, agentCount: 2, calendar: utc), calendar: utc)
        }
        #expect(page(5) == ["day", "one:single", "two:single", "joined", "three:single", "four:single", "five:single"])
        // The agents' talk before it was left out: the person still joined there.
        #expect(page(3) == ["day", "joined", "three:single", "four:single", "five:single"])
        // Their joining was left out with their first message: it is not said at a later one.
        #expect(page(2) == ["day", "four:single", "five:single"])
    }

    @Test func aGroupEndsWhenItsAuthorPausesLongerThanTheGap() throws {
        var link = link()
        let ids = counter()
        _ = try link.send(from: alpha, to: "Bravo", text: "one", now: start, makeID: ids)
        _ = try link.send(from: alpha, to: "Bravo", text: "two", now: start.addingTimeInterval(20), makeID: ids)
        _ = try link.send(from: alpha, to: "Bravo", text: "three", now: start.addingTimeInterval(400), makeID: ids)
        _ = try link.send(from: alpha, to: "Bravo", text: "four", now: start.addingTimeInterval(400 + HubTranscript.groupGap + 1), makeID: ids)
        let transcript = HubTranscript(posts: link.posts.map(\.post), agentCount: 2, calendar: utc)
        #expect(shape(transcript, calendar: utc) == ["day", "one:first", "two:middle", "three:last", "four:single"])
    }

    @Test func whoIsAtWorkIsSaidOnOneLine() {
        #expect(HubWorking.wordings(of: []).isEmpty)
        #expect(HubWorking.wordings(of: ["Tests"]) == ["Tests is working"])
        // Several are named together; a line too narrow for their names says how many they are.
        #expect(HubWorking.wordings(of: ["Backend", "Tests"]) == ["Backend and Tests are working", "2 members are working"])
        // Three names in the list wording of this Mac's language.
        let three = ["Backend", "Frontend", "Tests"].formatted(.list(type: .and, width: .standard))
        #expect(HubWorking.wordings(of: ["Backend", "Frontend", "Tests"]) == ["\(three) are working", "3 members are working"])
        // Beyond a few names, only the count.
        #expect(HubWorking.wordings(of: ["CEO", "Backend", "Frontend", "Tests"]) == ["4 members are working"])
        #expect(HubWorking.wordings(of: Array(repeating: "Member", count: 6)) == ["6 members are working"])
    }

    @Test func theFieldNamesWhoAMessageGoesTo() throws {
        var link = link()
        link.log.append(SessionLinkMessage(id: "old-all", kind: .message, from: alpha, to: bravo, text: "x", createdAt: start, audience: [bravo, charlie]))
        func audience(_ agents: Set<UUID>) -> String {
            HubHome.summary(of: SessionLinkConversation(agents: agents), posts: [], in: link).audience
        }
        #expect(audience([alpha]) == "Alpha")
        #expect(audience([alpha, bravo]) == "Alpha and Bravo")
        // The whole team is named in one word: five names would not fit the field.
        #expect(audience([alpha, bravo, charlie]) == "Everyone")
    }

    @Test func aCEOCalledCEOIsNotLabelledTwice() {
        #expect(HubCEOTag.isSaid(by: "CEO"))
        #expect(HubCEOTag.isSaid(by: " ceo "))
        #expect(!HubCEOTag.isSaid(by: "Alpha"))
        #expect(!HubCEOTag.isSaid(by: "CEO 2"))
        #expect(!HubCEOTag.isSaid(by: ""))
    }

    @Test func initialsTakeTwoLetters() {
        #expect(HubInitials.of("Alpha") == "AL")
        #expect(HubInitials.of("code review") == "CR")
        #expect(HubInitials.of("X") == "X")
        #expect(HubInitials.of("Tests-2") == "T2")
    }
}
