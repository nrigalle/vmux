import Foundation
import Testing
@testable import CmuxTrace

@Suite("Session links")
struct SessionLinkTests {
    private let author = UUID()
    private let reviewer = UUID()
    private let tests = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    private func link() -> SessionLink {
        SessionLink(workspaceID: UUID(), members: [
            SessionLinkMember(panelID: author, sessionID: nil, provider: .claude, name: "Author", role: "Implement the change.", rank: .technicalLead),
            SessionLinkMember(panelID: reviewer, sessionID: nil, provider: .codex, name: "Reviewer", role: "Challenge correctness.", supervisor: author, rank: .worker),
            SessionLinkMember(panelID: tests, sessionID: nil, provider: .claude, name: "Tests", role: "", supervisor: author, rank: .worker),
        ], brief: "Ship the cache fix.", createdAt: now)
    }

    private func counter(from start: Int = 0) -> () -> String {
        var next = start
        return { next += 1; return "m\(next)" }
    }

    @Test func aMessageReachesTheNamedMemberWhateverTheCase() throws {
        var link = link()
        let sent = try link.send(from: author, to: " reviewer ", text: "  Please review the diff. ", now: now, makeID: counter())
        #expect(sent.map(\.to) == [reviewer])
        #expect(sent[0].text == "Please review the diff.")
        #expect(link.nextDelivery(to: reviewer)?.id == "m1")
        #expect(link.nextDelivery(to: tests) == nil)
    }

    @Test func allReachesEveryOtherMember() throws {
        var link = link()
        let sent = try link.send(from: author, to: "ALL", text: "Status?", now: now, makeID: counter())
        #expect(Set(sent.map(\.to)) == [reviewer, tests])
    }

    @Test func refusalsSayWhatToDo() {
        var link = link()
        #expect(throws: SessionLinkError.notLinked) { try link.send(from: UUID(), to: "Reviewer", text: "x", now: now, makeID: counter()) }
        #expect(throws: SessionLinkError.toSelf) { try link.send(from: author, to: "Author", text: "x", now: now, makeID: counter()) }
        #expect(throws: SessionLinkError.emptyMessage) { try link.send(from: author, to: "Reviewer", text: "  \n", now: now, makeID: counter()) }
        #expect(throws: SessionLinkError.unknownMember(name: "Bob", members: ["Reviewer", "Tests"])) {
            try link.send(from: author, to: "Bob", text: "x", now: now, makeID: counter())
        }
        #expect(throws: SessionLinkError.tooLong) {
            try link.send(from: author, to: "Reviewer", text: String(repeating: "a", count: SessionLink.maxMessageLength + 1), now: now, makeID: counter())
        }
        link.end()
        #expect(throws: SessionLinkError.ended) { try link.send(from: author, to: "Reviewer", text: "x", now: now, makeID: counter()) }
    }

    @Test func noMessageCountEverPausesALinkAndAPausedOneHoldsDeliveries() throws {
        var link = link()
        let ids = counter()
        for _ in 0..<200 {
            let message = try link.send(from: author, to: "Reviewer", text: "again", now: now, makeID: ids)[0]
            link.markSent(message.id, at: now)
        }
        #expect(link.isActive)
        link.pause(.byPerson)
        let waiting = try link.send(from: author, to: "Reviewer", text: "later", now: now, makeID: ids)[0]
        #expect(link.nextDelivery(to: reviewer) == nil)
        // Resumed, it gets what waited, with no notice before it (wave M).
        link.resume(now: now)
        #expect(link.nextDelivery(to: reviewer)?.id == waiting.id)
    }

    @Test func aSentMessageStaysSentAndEndingDropsTheQueue() throws {
        var link = link()
        let ids = counter()
        let message = try link.send(from: author, to: "Reviewer", text: "one", now: now, makeID: ids)[0]
        #expect(link.log[0].state == .queued)
        link.markSent(message.id, at: now)
        #expect(link.log[0].state == .sent(at: now))
        // Sent is the end: recording it again changes nothing.
        link.markSent(message.id, at: now.addingTimeInterval(1))
        #expect(link.log[0].state == .sent(at: now))
        let queued = try link.send(from: author, to: "Tests", text: "two", now: now, makeID: ids)[0]
        link.end()
        #expect(link.log.first { $0.id == queued.id }?.state == .cancelled(reason: "The link ended."))
        #expect(link.log[0].state == .sent(at: now))
    }

    @Test func aMessageCountsAsSentOnlyOnceEnterWasPressed() {
        var message = SessionLinkMessage(id: "m", kind: .message, from: author, to: reviewer, text: "Hi", createdAt: now)
        #expect(message.sentAt == nil)
        message.state = .attempted(at: now)
        #expect(message.sentAt == nil)
        message.state = .sent(at: now.addingTimeInterval(3))
        #expect(message.sentAt == now.addingTimeInterval(3))
        message.state = .cancelled(reason: "")
        #expect(message.sentAt == nil)
        // A message to the person is shown in the hub at once: that is when it was sent.
        var toPerson = SessionLinkMessage(id: "p", kind: .message, from: author, to: SessionLink.ownerID, text: "Hi", createdAt: now)
        toPerson.state = .sent(at: now.addingTimeInterval(5))
        #expect(toPerson.sentAt == now.addingTimeInterval(5))
    }

    @Test @MainActor func linksOutliveARelaunchWithoutEndedOnes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("links.json")
        let first = TraceLinksModel(fileURL: file)
        let members = link().members
        let kept = try first.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "b")
        let typed = first.link(kept)!.log[0].id
        first.update(kept) { $0.markSent(typed, at: now) }
        let others = [
            SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: "X", role: ""),
            SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .codex, name: "Y", role: ""),
        ]
        let ended = try first.create(workspaceID: UUID(), workspaceName: "w", members: others, brief: "")
        first.update(ended) { $0.end() }
        let second = TraceLinksModel(fileURL: file)
        #expect(second.links.map(\.id) == [kept])
        // What was sent is still sent, as it was.
        #expect(second.links[0].log[0].state == .sent(at: now))
    }

    @Test func messageIDsNeverRepeatInALinkEvenWhenTheGeneratorDoes() throws {
        var link = link()
        // A generator that returns the same id again and again, as a short random id eventually does.
        let stuck = { "aaaaaaaaaaaa" }
        let first = try link.send(from: author, to: "all", text: "one", now: now, makeID: stuck)
        let second = try link.send(from: author, to: "Reviewer", text: "two", now: now, makeID: stuck)
        let ids = (first + second).map(\.id)
        #expect(Set(ids).count == 3)
        // Marking the newest as submitted touches it, not an older message with a look-alike id.
        link.markSent(second[0].id, at: now)
        #expect(link.log.first { $0.id == second[0].id }?.isPending == false)
        #expect(link.log.first { $0.id == first[0].id }?.isPending == true)
    }

    @Test func randomMessageIDsAreTwelveHexCharacters() {
        let id = TraceLinksModel.randomMessageID()
        #expect(id.count == 12)
        #expect(id.allSatisfy { $0.isHexDigit && !$0.isUppercase })
    }

    @MainActor
    @Test func aLinkIsRefusedWhenAMemberNameBreaksTheRulesWhoeverAsks() {
        let model = TraceLinksModel()
        func member(_ name: String) -> SessionLinkMember {
            SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: name, role: "")
        }
        #expect(throws: SessionLinkError.invalidName("all")) {
            try model.create(workspaceID: UUID(), workspaceName: "w", members: [member("all"), member("B")], brief: "")
        }
        #expect(throws: SessionLinkError.invalidName("a\"b")) {
            try model.create(workspaceID: UUID(), workspaceName: "w", members: [member("A"), member("a\"b")], brief: "")
        }
        #expect(throws: SessionLinkError.duplicateName("lead")) {
            try model.create(workspaceID: UUID(), workspaceName: "w", members: [member("Lead"), member("lead")], brief: "")
        }
        #expect(model.links.isEmpty)
    }

    // MARK: Delivery states

    @Test func anAttemptIsRecordedBeforeTypingAndEndsSent() throws {
        var link = link()
        let ids = counter()
        let a = try link.send(from: author, to: "Reviewer", text: "a", now: now, makeID: ids)[0]
        let b = try link.send(from: author, to: "Reviewer", text: "b", now: now, makeID: ids)[0]

        let first = link.markAttempted(a.id, at: now)
        // Being typed is not waiting any more: it cannot be attempted twice.
        let second = link.markAttempted(a.id, at: now)
        #expect(first)
        #expect(!second)
        #expect(link.nextDelivery(to: reviewer) == nil)
        #expect(link.log[0].state == .attempted(at: now) && link.log[0].isUnresolved && !link.log[0].isPending)
        // Enter was pressed: it is sent, and nothing follows it.
        link.markSent(a.id, at: now.addingTimeInterval(2))
        #expect(link.log[0].state == .sent(at: now.addingTimeInterval(2)) && !link.log[0].isUnresolved)
        // A sent message cannot be attempted again.
        let third = link.markAttempted(a.id, at: now)
        #expect(!third)
        #expect(link.log[1].state == .queued)
    }

    /// Restore holds an interrupted attempt for reconciliation and never dispatches it twice.
    @MainActor
    @Test func aRestartNeverRetypesWhatWasBeingTypedOrSent() throws {
        var link = link()
        let ids = counter()
        let typing = try link.send(from: author, to: "Reviewer", text: "typing", now: now, makeID: ids)[0]
        let submitted = try link.send(from: author, to: "Reviewer", text: "submitted", now: now, makeID: ids)[0]
        let waiting = try link.send(from: author, to: "Reviewer", text: "waiting", now: now, makeID: ids)[0]
        link.markAttempted(typing.id, at: now)
        link.markAttempted(submitted.id, at: now)
        link.markSent(submitted.id, at: now)

        // Restore preserves the attempt until the provider record establishes its outcome.
        let read = try JSONDecoder().decode([SessionLink].self, from: JSONEncoder().encode([link]))
        var restored = TraceLinksModel.restored(read)[0]
        let attempt = try #require(restored.log.first { $0.id == typing.id })
        #expect(attempt.state == .attempted(at: now))
        #expect(attempt.sentAt == nil && !attempt.isPending && attempt.isUnresolved)
        #expect(restored.log.first { $0.id == submitted.id }?.state == .sent(at: now))
        // Later messages wait too; a second attempt cannot replay the interrupted message.
        #expect(restored.nextDelivery(to: reviewer) == nil)
        let replayed = restored.markAttempted(typing.id, at: now)
        #expect(!replayed)
        // A confirmed provider record releases the untouched queued message.
        restored.markSent(typing.id, at: now)
        #expect(restored.nextDelivery(to: reviewer)?.id == waiting.id)
    }

    @MainActor
    @Test func everyOpenMessageIsSavedWhateverItsAgeWithTheNewestSettledOnes() throws {
        var link = link()
        let ids = counter()
        // 230 settled messages, then 260 still waiting: more than the display limit of each kind.
        for _ in 0..<230 {
            let message = try link.send(from: author, to: "Reviewer", text: "done", now: now, makeID: ids)[0]
            link.markAttempted(message.id, at: now)
            link.markSent(message.id, at: now)
        }
        link.pause(.byPerson)
        for _ in 0..<260 { _ = try link.send(from: author, to: "Reviewer", text: "queued", now: now, makeID: ids) }

        let stored = TraceLinksModel.stored(link)
        #expect(stored.log.filter(\.isUnresolved).count == 260)
        #expect(stored.log.filter { !$0.isUnresolved }.count == 200)
        // The settled ones kept are the newest, and the order is unchanged.
        #expect(stored.log.first?.id == "m31")
        #expect(stored.log.map(\.id) == link.log.suffix(460).map(\.id))
    }

    @MainActor
    @Test func typingDoesNotStartWhenItsRecordCannotBeSaved() throws {
        let directory = try TestDirectory()
        let model = TraceLinksModel(fileURL: directory.url.appendingPathComponent("links.json"))
        let a = SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: "A", role: "", rank: .technicalLead)
        let b = SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .codex, name: "B", role: "", supervisor: a.panelID, rank: .worker)
        let linkID = try model.create(workspaceID: UUID(), workspaceName: "w", members: [a, b], brief: "")
        #expect(model.storageError == nil)
        // From here the folder takes no new file, so nothing can be saved.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.url.path) }

        let message = try #require(model.link(linkID)?.log.first)
        #expect(!model.beginAttempt(message.id, in: linkID))
        #expect(model.storageError != nil)
        // Still waiting, in memory: nothing was typed, nothing is lost.
        #expect(model.link(linkID)?.log.first { $0.id == message.id }?.isPending == true)
    }

    /// Dispatch starts only after its unresolved attempt is saved, and restore cannot replay it.
    @MainActor
    @Test func anAttemptIsOnDiskBeforeAnythingIsTyped() throws {
        let directory = try TestDirectory()
        let url = directory.url.appendingPathComponent("links.json")
        let model = TraceLinksModel(fileURL: url)
        let a = SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: "A", role: "", rank: .technicalLead)
        let b = SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .codex, name: "B", role: "", supervisor: a.panelID, rank: .worker)
        let linkID = try model.create(workspaceID: UUID(), workspaceName: "w", members: [a, b], brief: "")
        let message = try model.send(from: a.panelID, to: "B", text: "hello")[0]
        #expect(model.beginAttempt(message.id, in: linkID))
        #expect(model.storageError == nil)

        // The app stops right here. The next launch finds the attempt and never types it again.
        let relaunched = TraceLinksModel(fileURL: url)
        let read = try #require(relaunched.link(linkID)?.log.first { $0.id == message.id })
        let saved = try #require(model.link(linkID)?.log.first { $0.id == message.id })
        guard case .attempted = read.state else { Issue.record("Missing saved attempt"); return }
        #expect(read.state == saved.state)
        #expect(read.sentAt == nil && !read.isPending && read.isUnresolved)
        let bytes = try Data(contentsOf: url)
        #expect(!relaunched.beginAttempt(message.id, in: linkID))
        #expect(try Data(contentsOf: url) == bytes)
        #expect(relaunched.link(linkID)?.nextDelivery(to: b.panelID)?.id != message.id)
    }

    // MARK: The links file

    @MainActor
    @Test func aVersionOneFileIsReadAndTheNextSaveWritesTheVersionedLayout() throws {
        let directory = try TestDirectory()
        let url = directory.url.appendingPathComponent("links.json")
        // Version 1: the bare list, as written in September 2026.
        try JSONEncoder().encode([link()]).write(to: url)

        let model = TraceLinksModel(fileURL: url)
        #expect(model.links.count == 1)
        #expect(model.storageError == nil)

        _ = try model.send(from: author, to: "Reviewer", text: "hello")
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(written?["version"] as? Int == SessionLinkDocument.currentVersion)
        #expect((written?["links"] as? [Any])?.count == 1)
        #expect(TraceLinksModel(fileURL: url).links.count == 1)
    }

    @MainActor
    @Test func aFileThisBuildCannotReadIsSetAsideNotOverwritten() throws {
        let directory = try TestDirectory()
        let url = directory.url.appendingPathComponent("links.json")
        // This build's own number over links it cannot make sense of: a damaged file.
        let damaged = Data(#"{"version": 3, "links": [{"shape": "unknown"}]}"#.utf8)
        try damaged.write(to: url)

        let model = TraceLinksModel(fileURL: url, now: { Date(timeIntervalSince1970: 1_900_000_000) })
        #expect(model.links.isEmpty)
        #expect(model.storageError?.contains("links.unreadable-1900000000.json") == true)
        let backup = directory.url.appendingPathComponent("links.unreadable-1900000000.json")
        #expect(try Data(contentsOf: backup) == damaged)
    }

    // MARK: Found in review, 5 Oct 2026

    @MainActor
    @Test func aFileThatCannotBeSetAsideIsNeverWrittenOver() throws {
        let directory = try TestDirectory()
        let url = directory.url.appendingPathComponent("links.json")
        let damaged = Data(#"{"version": 3, "links": [{"shape": "unknown"}]}"#.utf8)
        try damaged.write(to: url)
        // The folder refuses new files, so the unreadable file cannot be copied aside.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.url.path)
        let model = TraceLinksModel(fileURL: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.url.path)
        #expect(model.storageError == "The saved teams could not be read or copied aside. Nothing is saved, so no team is started and no message is typed, until that file is moved away and the app is reopened.")

        // Writing is possible again, and still refused: the only copy of those bytes is the
        // file. A team that cannot be saved is not started.
        let a = SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: "A", role: "", rank: .technicalLead)
        let b = SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .codex, name: "B", role: "", supervisor: a.panelID, rank: .worker)
        #expect(throws: SessionLinkError.notSaved) {
            try model.create(workspaceID: UUID(), workspaceName: "w", members: [a, b], brief: "")
        }
        #expect(model.links.isEmpty)
        #expect(try Data(contentsOf: url) == damaged)
        #expect(model.storageError != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.url.path) == ["links.json"])
    }

    @MainActor
    @Test func aFileThatExistsButCannotBeReadIsNotTakenForMissing() throws {
        let directory = try TestDirectory()
        let url = directory.url.appendingPathComponent("links.json")
        // A folder where the file should be: it is there, and reading it fails.
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let model = TraceLinksModel(fileURL: url)
        #expect(model.storageError != nil)
    }

    @MainActor
    @Test func aMessageBeingTypedIsSavedWhateverItsAge() throws {
        var link = link()
        let ids = counter()
        let typing = try link.send(from: author, to: "Reviewer", text: "being typed", now: now, makeID: ids)[0]
        link.markAttempted(typing.id, at: now)
        #expect(link.log[0].state == .attempted(at: now) && link.log[0].isUnresolved)
        for _ in 0..<250 {
            let message = try link.send(from: author, to: "Reviewer", text: "done", now: now, makeID: ids)[0]
            link.markAttempted(message.id, at: now)
            link.markSent(message.id, at: now)
        }
        let stored = TraceLinksModel.stored(link)
        #expect(stored.log.contains { $0.id == typing.id })
        #expect(stored.log.count == 201)
    }

    @Test func aReferenceGeneratorThatRepeatsStillProducesUniqueMessages() throws {
        var link = link()
        let stuck = { "aaaaaaaaaaaa" }
        var sent: [SessionLinkMessage] = []
        for _ in 0..<12 { sent += try link.send(from: author, to: "Reviewer", text: "x", now: now, makeID: stuck) }
        #expect(Set(sent.map(\.id)).count == 12)
    }

    @MainActor
    @Test func theFileSaysItIsVersionFiveAndOlderLayoutsStillLoad() throws {
        let directory = try TestDirectory()
        let url = directory.url.appendingPathComponent("links.json")
        // Version 2, as written before the hub: the envelope around links without its fields.
        let versionTwo = try JSONSerialization.data(withJSONObject: [
            "version": 2,
            "links": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(link()))],
        ])
        try versionTwo.write(to: url)
        let model = TraceLinksModel(fileURL: url)
        #expect(model.links.count == 1)
        #expect(model.storageError == nil)
        _ = try model.send(from: author, to: "Reviewer", text: "hello")
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        // A build that only knows version 2 refuses this file instead of dropping what it holds.
        #expect(written?["version"] as? Int == SessionLinkDocument.currentVersion)
    }
}
