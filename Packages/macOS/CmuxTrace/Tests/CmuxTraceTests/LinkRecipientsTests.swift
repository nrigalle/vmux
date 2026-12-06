import Foundation
import Testing
@testable import CmuxTrace

/// A message to several named members: one post, for those members and nobody else, refused
/// whole when one name reaches nobody.
@Suite("Named recipients")
struct LinkRecipientsTests {
    private let alpha = UUID()
    private let bravo = UUID()
    private let charlie = UUID()
    private let delta = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    private func team() -> SessionLink {
        SessionLink(workspaceID: UUID(), members: [
            SessionLinkMember(panelID: alpha, sessionID: nil, provider: .claude, name: "Alpha", role: "", rank: .technicalLead),
            SessionLinkMember(panelID: bravo, sessionID: nil, provider: .codex, name: "Bravo", role: "", supervisor: alpha, rank: .worker),
            SessionLinkMember(panelID: charlie, sessionID: nil, provider: .claude, name: "Charlie", role: "", supervisor: alpha, rank: .worker),
            SessionLinkMember(panelID: delta, sessionID: nil, provider: .claude, name: "Delta Two", role: "", supervisor: alpha, rank: .worker),
        ], brief: "", createdAt: now)
    }

    private func counter() -> () -> String {
        var next = 0
        return { next += 1; return "m\(next)" }
    }

    @Test func namesAreReadWithSpacesInAnyCaseAndOnceEach() throws {
        var link = team()
        let sent = try link.send(from: alpha, to: " bravo , Delta Two,BRAVO ,, ", text: "x", now: now, makeID: counter())
        #expect(sent.map(\.to) == [bravo, delta])
        #expect(sent.allSatisfy { $0.audience == [bravo, delta] })
        // One name is still one recipient, as before.
        let one = try link.send(from: alpha, to: "Charlie", text: "y", now: now, makeID: counter())
        #expect(one.map(\.to) == [charlie] && one[0].audience == [charlie])
        // Every other member by name is a post for those members, as "all" is.
        let everyone = try link.send(from: alpha, to: "Bravo,Charlie,Delta Two", text: "z", now: now, makeID: counter())
        #expect(everyone.map(\.to) == [bravo, charlie, delta])
    }

    @Test func oneNameThatReachesNobodyRefusesTheWholeMessage() {
        var link = team()
        let before = link
        #expect(throws: SessionLinkError.unknownMember(name: "Echo", members: ["Bravo", "Charlie", "Delta Two"])) {
            try link.send(from: alpha, to: "Bravo,Echo,Charlie", text: "x", now: now, makeID: counter())
        }
        // Its own name, a list with nothing in it, and the words kept for everyone or the person.
        #expect(throws: SessionLinkError.toSelf) { try link.send(from: alpha, to: "Bravo,Alpha", text: "x", now: now, makeID: counter()) }
        #expect(throws: SessionLinkError.unknownMember(name: " , ", members: ["Bravo", "Charlie", "Delta Two"])) {
            try link.send(from: alpha, to: " , ", text: "x", now: now, makeID: counter())
        }
        #expect(throws: SessionLinkError.unknownMember(name: "all", members: ["Bravo", "Charlie", "Delta Two"])) {
            try link.send(from: alpha, to: "Bravo,all", text: "x", now: now, makeID: counter())
        }
        #expect(throws: SessionLinkError.unknownMember(name: "@owner", members: ["Bravo", "Charlie", "Delta Two"])) {
            try link.send(from: alpha, to: "Bravo,@owner", text: "x", now: now, makeID: counter())
        }
        // Nothing was queued for the names that were right.
        #expect(link == before)
    }

    @Test func aMemberThatLeftRefusesTheWholeMessageAndIsNamedAsGone() throws {
        var link = team()
        _ = try link.dismiss(charlie, by: .owner, now: now, makeID: counter())
        let before = link
        #expect(throws: SessionLinkError.alreadyLeft("Charlie")) {
            try link.send(from: alpha, to: "Bravo,Charlie", text: "x", now: now, makeID: counter())
        }
        #expect(throws: SessionLinkError.alreadyLeft("Charlie")) { try link.send(from: alpha, to: "charlie", text: "x", now: now, makeID: counter()) }
        #expect(link == before)
        // Everyone is everyone still in the team.
        let everyone = try link.send(from: alpha, to: "all", text: "x", now: now, makeID: counter())
        #expect(everyone.map(\.to) == [bravo, delta])
    }

    @Test func whoAPostWasForIsFixedWhenItIsSent() throws {
        var link = team()
        let ids = counter()
        let sent = try link.send(from: alpha, to: "Bravo,Charlie", text: "x", now: now, makeID: ids)
        let conversation = SessionLinkConversation(agents: [alpha, bravo, charlie])
        // A member leaves, another joins: the post is still for the two it was written for.
        _ = try link.dismiss(charlie, by: .owner, now: now, makeID: ids)
        link.members.append(SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: "Echo", role: ""))
        let post = try #require(link.posts.first)
        #expect(post.conversation == conversation)
        #expect(post.post.deliveries.map(\.to) == [bravo, charlie])
        #expect(link.log.first { $0.id == sent[0].id }?.audience == [bravo, charlie])
        // Its reader is still told who else it went to, by the name that member had.
        #expect(link.otherRecipients(of: sent[0]).map(\.name) == ["Charlie"])
        // And it survives a save whole, with what is left of it.
        let read = try JSONDecoder().decode(SessionLink.self, from: JSONEncoder().encode(link))
        #expect(read.posts.first?.conversation == conversation)
    }

    @Test @MainActor func theModelSavesANamedPostBeforeItAnswers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cmux-recipients-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("teams.json")
        let model = TraceLinksModel(fileURL: url, now: { [now] in now })
        let linkID = try model.create(workspaceID: UUID(), workspaceName: "w", members: team().members, brief: "")
        let sent = try model.send(from: alpha, to: "Bravo, Charlie", text: "Freeze the schema.")
        #expect(sent.count == 2)
        let saved = try #require(TraceLinksModel(fileURL: url).link(linkID))
        #expect(saved.posts.map(\.conversation) == [SessionLinkConversation(agents: [alpha, bravo, charlie])])
        // A wrong name leaves the file as it was.
        let before = try Data(contentsOf: url)
        #expect(throws: SessionLinkError.unknownMember(name: "Echo", members: ["Bravo", "Charlie", "Delta Two"])) {
            try model.send(from: alpha, to: "Bravo,Echo", text: "x")
        }
        #expect(try Data(contentsOf: url) == before)
    }
}
