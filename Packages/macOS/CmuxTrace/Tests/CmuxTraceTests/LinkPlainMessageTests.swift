import Foundation
import Testing
@testable import CmuxTrace

/// Plain team conversations keep their routing and delivery without reporting protocol fields.
@Suite("Plain team messages")
struct LinkPlainMessageTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let lead = UUID()
    private let worker = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    /// Builds the four seats with their normal reporting line.
    private func team() -> SessionLink {
        var members = [(ceo, "CEO"), (cto, "CTO"), (lead, "Lead"), (worker, "Worker")].map {
            SessionLinkMember(panelID: $0.0, sessionID: nil, provider: .codex, name: $0.1, role: "")
        }
        members[2].rank = .technicalLead
        members[3].rank = .worker
        members[3].supervisor = lead
        var link = SessionLink(workspaceID: UUID(), members: members, brief: "", createdAt: now)
        link.setCEO(ceo)
        link.setCTO(cto)
        return link
    }

    /// Old protocol fields are ignored even when their shapes are no longer meaningful.
    @Test func oldTagsAndDebtsDoNotPreventLoading() throws {
        let message = SessionLinkMessage(id: "old-id", kind: .message, from: worker, to: lead, text: "I need another example.", createdAt: now)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(message)) as? [String: Any])
        object["tag"] = ["removed-tag": ["arbitrary": true]]
        object["taskID"] = ["old": "reference"]
        object["owes"] = ["reply": "old debt"]
        let read = try JSONDecoder().decode(SessionLinkMessage.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(read.text == message.text && read.from == worker && read.to == lead && read.id == message.id)
        let saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(read)) as? [String: Any])
        #expect(saved["tag"] == nil && saved["taskID"] == nil && saved["owes"] == nil)
    }

    /// Loading old or current layouts retires only reminders that were never typed.
    @MainActor @Test(arguments: [13, 14])
    func aLoadCancelsUntypedTurnEndReminders(version: Int) throws {
        let directory = try TestDirectory()
        let file = directory.url.appendingPathComponent("links.json")
        var link = team()
        let text = "AGENTS cmux #aaaaaaaaaaaa: Before your turn ends: cmux tell \"Lead\" --result \"<summary>\"."
        let states: [SessionLinkMessage.State] = [.queued, .attempted(at: now), .sent(at: now), .cancelled(reason: "Cleared")]
        link.log = states.enumerated().map { index, state in
            var message = SessionLinkMessage(id: String(format: "%012x", index + 1), kind: .notice, from: nil, to: worker, text: text, createdAt: now, state: state)
            if index > 0 { message.typedText = text }
            return message
        }
        let ordinary = SessionLinkMessage(id: "bbbbbbbbbbbb", kind: .message, from: lead, to: worker, text: text, createdAt: now)
        var typed = SessionLinkMessage(id: "cccccccccccc", kind: .notice, from: nil, to: worker, text: text, createdAt: now)
        typed.typedText = text
        link.log += [ordinary, typed]
        var document = SessionLinkDocument(links: [link])
        document.version = version
        try JSONEncoder().encode(document).write(to: file)
        let model = TraceLinksModel(fileURL: file, now: { now })
        let loaded = try #require(model.link(link.id))
        #expect(loaded.log[0].state == .cancelled(reason: SessionLink.retiredNoticeReason))
        for old in link.log.dropFirst() {
            let read = try #require(loaded.log.first { $0.id == old.id })
            // An interrupted attempt waits for provider-record reconciliation.
            let expected: SessionLinkMessage.State = switch old.state {
            case .queued, .sent, .cancelled: old.state
            case .attempted: old.state
            }
            #expect(read.state == expected && read.text == old.text && read.typedText == old.typedText)
        }
        #expect(loaded.nextDelivery(to: worker) == nil)
        let reloaded = try #require(TraceLinksModel(fileURL: file, now: { now }).link(link.id))
        #expect(reloaded.log[0].state == .cancelled(reason: SessionLink.retiredNoticeReason))
    }

    /// Ordinary questions and results use the hierarchy; staffing decisions stay with the lead.
    /// Settled old work records age out normally, without being retained as reporting debts.
    @MainActor @Test func oldTaggedWorkDoesNotRetainReportingEvidence() throws {
        var link = team()
        let old = SessionLinkMessage(id: "old-task", kind: .message, from: cto, to: lead, text: "Check the export.", createdAt: now, state: .sent(at: now))
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        object["tag"] = ["task": [:]]
        link.log = [try JSONDecoder().decode(SessionLinkMessage.self, from: JSONSerialization.data(withJSONObject: object))]
        for index in 0...TraceLinksModel.storedLogLimit {
            link.log.append(SessionLinkMessage(id: "new-\(index)", kind: .message, from: ceo, to: cto, text: "The plan is unchanged.", createdAt: now, state: .sent(at: now)))
        }
        let stored = TraceLinksModel.stored(link)
        #expect(!stored.log.contains { $0.id == old.id })
        #expect(stored.log.count == TraceLinksModel.storedLogLimit)
    }
    @Test(arguments: [SessionLink.PauseReason.byPerson, .memberClosed, .messageLimit])
    func aPausedTeamStillDeliversOwnerMessagesToTheCEO(reason: SessionLink.PauseReason) throws {
        var link = team()
        link.log.append(SessionLinkMessage(id: "intro", kind: .introduction, from: nil, to: ceo, text: "Rules", createdAt: now))
        let held = try tell(&link, from: cto, to: "CEO")
        try tell(&link, from: ceo, to: "CTO")
        link.pause(reason, now: now)
        var sequence = 0
        let owner = try link.sendFromOwner(to: [ceo], text: "Fixed, resume.", now: now, makeID: {
            sequence += 1
            return "owner\(sequence)"
        })
        #expect(link.nextDelivery(to: ceo)?.id == owner.first { $0.to == ceo }?.id)
        #expect(link.nextDelivery(to: cto) == nil)
        #expect(link.state == .paused(reason: reason))
        link.markSent(owner[0].id, at: now)
        #expect(link.nextDelivery(to: ceo) == nil)
        #expect(link.log.first { $0.id == held.id }?.isPending == true)
        link.resume(now: now)
        #expect(link.nextDelivery(to: ceo)?.id == "intro")
        link.end()
        #expect(link.nextDelivery(to: ceo) == nil)
    }

    /// Sends one ordinary message with an internal identity.
    @discardableResult
    private func tell(_ link: inout SessionLink, from: UUID, to: String) throws -> SessionLinkMessage {
        let id = "m\(link.log.count + 1)"
        return try link.send(from: from, to: to, text: "Work", now: now, makeID: { id })[0]
    }

    @Test func plainMessagesKeepTheHierarchyAndDoNotRemoveWorkers() throws {
        var link = team()
        let result = try link.send(from: worker, to: "Lead", text: "The export is ready.", now: now, makeID: { "result" })[0]
        #expect(link.status(of: worker) == .onTeam && link.log.count == 1)
        #expect(result.from == worker && result.to == lead && result.text == "The export is ready.")
        _ = try link.send(from: lead, to: "Worker", text: "Please check the header too.", now: now, makeID: { "next" })
        _ = try link.send(from: lead, to: "CTO", text: "Do we still need the old export?", now: now, makeID: { "question" })
        _ = try link.send(from: cto, to: "Lead", text: "Keep it for now.", now: now, makeID: { "answer" })
        #expect(throws: SessionLinkError.self) { try link.send(from: worker, to: "CTO", text: "Ready.", now: now, makeID: { "refused" }) }
        #expect(throws: SessionLinkError.ownerThroughCEO(ceo: "CEO")) { try link.send(from: worker, to: "@owner", text: "Ready.", now: now, makeID: { "refused" }) }
        #expect(link.status(of: worker) == .onTeam)
        try link.letGo(worker, by: .member(lead), why: "Done.", now: now)
        #expect(link.status(of: worker) == .retiring)
        link.confirmLetGo(worker, now: now)
        #expect(link.status(of: worker) == .parked)
    }

}
