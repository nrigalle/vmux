import Foundation
import Testing
@testable import CmuxTrace

/// What the links model promises about saving: what it accepts is on disk first, and what it
/// could not save it refuses, leaving the link as it was.
@MainActor
@Suite("Saving links")
struct LinkSavingTests {
    private let alpha = UUID()
    private let bravo = UUID()
    private let charlie = UUID()

    private var members: [SessionLinkMember] {
        [
            SessionLinkMember(panelID: alpha, sessionID: nil, provider: .claude, name: "Alpha", role: "", rank: .technicalLead),
            SessionLinkMember(panelID: bravo, sessionID: nil, provider: .codex, name: "Bravo", role: "", supervisor: alpha, rank: .worker),
            SessionLinkMember(panelID: charlie, sessionID: nil, provider: .claude, name: "Charlie", role: "", supervisor: alpha, rank: .worker),
        ]
    }

    /// A model over a file that saves, with one team in it.
    private func team(in directory: TestDirectory) throws -> (model: TraceLinksModel, linkID: UUID, file: URL) {
        let file = directory.url.appendingPathComponent("links.json")
        let model = TraceLinksModel(fileURL: file)
        let linkID = try model.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "")
        #expect(model.storageError == nil)
        return (model, linkID, file)
    }

    /// Makes every save in a folder fail, or work again: a folder that takes no new file
    /// refuses the atomic replacement of the links file.
    private func setWritable(_ isWritable: Bool, _ directory: TestDirectory) throws {
        try FileManager.default.setAttributes([.posixPermissions: isWritable ? 0o755 : 0o555], ofItemAtPath: directory.url.path)
    }

    /// A restart right after sending keeps the send's retry identity.
    @Test func aLogicalSendSurvivesARestart() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        let sent = try model.send(from: bravo, to: "Alpha", text: "Finished.", sendID: "send-1")
        let restored = TraceLinksModel(fileURL: file)
        let retried = try restored.send(from: bravo, to: "Alpha", text: "Finished.", sendID: "send-1")
        #expect(retried.map(\.id) == sent.map(\.id))
        #expect(restored.link(linkID)?.log.filter { $0.sendID == "send-1" }.count == 1)
        let repeated = try restored.send(from: bravo, to: "Alpha", text: "Finished.", sendID: "send-2")
        #expect(repeated.map(\.id) != sent.map(\.id))
    }

    /// A failed save leaves no message and no retry marker behind.
    @Test func aFailedLogicalSendLeavesNothing() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        let before = model.link(linkID)
        let bytes = try Data(contentsOf: file)
        try setWritable(false, directory)
        defer { try? setWritable(true, directory) }
        #expect(throws: SessionLinkError.notSaved) {
            try model.send(from: bravo, to: "Alpha", text: "Waiting.", sendID: "send-1")
        }
        #expect(model.link(linkID) == before)
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test func aMessageThatCannotBeSavedIsRefusedAndTheLinkStaysAsItWas() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        let before = try #require(model.link(linkID))
        let onDisk = try Data(contentsOf: file)

        try setWritable(false, directory)
        defer { try? setWritable(true, directory) }
        #expect(throws: SessionLinkError.notSaved) { try model.send(from: alpha, to: "Bravo", text: "hello") }
        #expect(throws: SessionLinkError.notSaved) { try model.send(from: alpha, to: "all", text: "hello") }
        // Nothing of the four is left behind, in memory or on disk, and the person is told.
        #expect(model.link(linkID) == before)
        #expect(try Data(contentsOf: file) == onDisk)
        #expect(model.storageError != nil)

        // Saving works again: the same message is accepted, and a relaunch finds it.
        try setWritable(true, directory)
        let sent = try model.send(from: alpha, to: "Bravo", text: "hello")
        #expect(model.storageError == nil)
        #expect(TraceLinksModel(fileURL: file).link(linkID)?.log.contains { $0.id == sent[0].id } == true)
    }

    @Test func aTeamThatCannotBeSavedIsRefusedAndLeavesNothingBehind() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        let before = model.links
        let onDisk = try Data(contentsOf: file)
        // A second team that would take Bravo out of the first.
        let delta = UUID()
        let second = [members[1], SessionLinkMember(panelID: delta, sessionID: nil, provider: .claude, name: "Delta", role: "")]

        try setWritable(false, directory)
        defer { try? setWritable(true, directory) }
        #expect(throws: SessionLinkError.notSaved) {
            try model.create(workspaceID: UUID(), workspaceName: "w", members: second, brief: "")
        }
        // Nothing of it exists, in memory or on disk. Bravo is still in its team, which goes on.
        #expect(model.links == before)
        #expect(model.link(containing: bravo)?.id == linkID)
        #expect(model.link(containing: delta) == nil)
        #expect(try Data(contentsOf: file) == onDisk)
        #expect(model.storageError != nil)

        // Saving works again: the team is made, and only now does Bravo leave the first one.
        try setWritable(true, directory)
        let secondID = try model.create(workspaceID: UUID(), workspaceName: "w", members: second, brief: "")
        #expect(model.storageError == nil)
        #expect(model.link(linkID)?.state == .ended)
        #expect(model.link(containing: bravo)?.id == secondID)
        #expect(TraceLinksModel(fileURL: file).links.map(\.id) == [secondID])
    }

    /// The exact dispatch text survives with its unresolved attempt, without a replay.
    @Test func theTextTypedIsSavedWithItsAttempt() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        let sent = try model.send(from: alpha, to: "all", text: "hello")
        let typed = "AGENTS Alpha #\(sent[0].id): [all] hello"
        #expect(model.beginAttempt(sent[0].id, in: linkID, typedText: typed))
        #expect(model.link(linkID)?.log.first { $0.id == sent[0].id }?.typedText == typed)

        // Restore keeps the text and attempt for provider reconciliation, without inventing receipt.
        let restored = TraceLinksModel(fileURL: file)
        let relaunched = try #require(restored.link(linkID)?.log.first { $0.id == sent[0].id })
        #expect(relaunched.typedText == typed)
        #expect(relaunched.state == model.link(linkID)?.log.first { $0.id == sent[0].id }?.state)
        guard case .attempted = relaunched.state else { Issue.record("Missing saved attempt"); return }
        #expect(relaunched.sentAt == nil && !relaunched.isPending && relaunched.isUnresolved)
        #expect(!restored.beginAttempt(sent[0].id, in: linkID, typedText: typed))
        #expect(restored.link(linkID)?.nextDelivery(to: relaunched.to) == nil)
    }

    @Test func anAttemptThatCannotBeSavedLeavesTheMessageWaitingWithNoTypedText() throws {
        let directory = try TestDirectory()
        let (model, linkID, _) = try team(in: directory)
        let sent = try model.send(from: alpha, to: "Bravo", text: "hello")
        let before = try #require(model.link(linkID))

        try setWritable(false, directory)
        defer { try? setWritable(true, directory) }
        #expect(!model.beginAttempt(sent[0].id, in: linkID, typedText: "From Alpha: hello"))
        // Nothing may be typed, and nothing says it was: the message waits as before.
        #expect(model.link(linkID) == before)
        #expect(model.storageError != nil)
    }

    @Test func aDeliveryStateStaysInMemoryWhenItCannotBeSaved() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        let introduction = try #require(model.link(linkID)?.log.first)

        try setWritable(false, directory)
        defer { try? setWritable(true, directory) }
        // Enter was pressed in a terminal: that happened, saved or not, and is never rolled back.
        model.update(linkID) { $0.markSent(introduction.id, at: Date(timeIntervalSince1970: 1_900_000_000)) }
        #expect(model.link(linkID)?.log.first?.isPending == false)
        #expect(model.storageError != nil)

        // The next save that works carries it.
        try setWritable(true, directory)
        _ = try model.send(from: alpha, to: "Bravo", text: "hello")
        #expect(model.storageError == nil)
        #expect(TraceLinksModel(fileURL: file).link(linkID)?.log.first?.state == .sent(at: Date(timeIntervalSince1970: 1_900_000_000)))
    }

    /// Attempts retain their unknown outcome; retired states stay settled and never replay.
    @Test func statesAnEarlierBuildSavedReadAsSentAndAreNeverTypedAgain() throws {
        let written = Date(timeIntervalSince1970: 1_900_000_000)
        let then = written.addingTimeInterval(4)
        /// A message saved in a state, read back as a launch reads it.
        func read(_ state: SessionLinkMessage.State, to recipient: UUID) throws -> SessionLinkMessage {
            let saved = SessionLinkMessage(id: "0123456789ab", kind: .message, from: alpha, to: recipient, text: "hello", createdAt: written, state: state)
            return try JSONDecoder().decode(SessionLinkMessage.self, from: JSONEncoder().encode(saved))
        }
        // An attempt keeps its date and remains unresolved; retired states keep their settled dates.
        let legacy: [(String, Date)] = [
            ("attempted", then), ("submitted", then), ("received", then),
            ("typedNotSubmitted", written), ("submissionUnconfirmed", written), ("unconfirmed", written), ("sentChanged", written)
        ]
        for (key, sentAt) in legacy {
            let saved = SessionLinkMessage(id: "0123456789ab", kind: .message, from: alpha, to: bravo, text: "hello", createdAt: written)
            var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
            let payload: [String: Any] = ["attempted", "submitted", "received"].contains(key)
                ? ["at": then.timeIntervalSinceReferenceDate] : (key == "typedNotSubmitted" ? ["reason": "Held"] : [:])
            object["state"] = [key: payload]
            let message = try JSONDecoder().decode(SessionLinkMessage.self, from: JSONSerialization.data(withJSONObject: object))
            let isAttempt = key == "attempted"
            #expect(message.state == (isAttempt ? .attempted(at: sentAt) : .sent(at: sentAt)))
            #expect(!message.isPending && message.isUnresolved == isAttempt)
            #expect(message.sentAt == (isAttempt ? nil : sentAt))
            let encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(message)) as? [String: Any])
            #expect((encoded["state"] as? [String: Any])?[isAttempt ? "attempted" : "sent"] != nil)
        }
        let changed = try read(.cancelled(reason: "It was changed in the prompt, then sent from there."), to: bravo)
        #expect(changed.state == .sent(at: written) && !changed.isPending)
        // A message to the person uses the same sent state.
        let toPerson = try read(.sent(at: then), to: SessionLink.ownerID)
        #expect(toPerson.state == .sent(at: then) && toPerson.sentAt == then && !toPerson.isPending)
        // What this build still writes reads as it was saved: only what waits is still to type.
        #expect(try read(.queued, to: bravo).state == .queued)
        #expect(try read(.queued, to: bravo).isPending)
        #expect(try read(.sent(at: then), to: bravo).state == .sent(at: then))
        let cancelled = try read(.cancelled(reason: SessionLink.endedReason), to: bravo)
        #expect(cancelled.state == .cancelled(reason: SessionLink.endedReason) && !cancelled.isPending && cancelled.sentAt == nil)
    }
}
