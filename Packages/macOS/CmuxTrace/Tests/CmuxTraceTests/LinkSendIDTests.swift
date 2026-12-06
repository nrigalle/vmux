import Foundation
import Testing
@testable import CmuxTrace

/// Stable send ids: a `cmux tell` retry is never queued twice, a deliberate repeat always is.
@Suite("Send ids")
struct LinkSendIDTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    /// A two-seat team: the CEO may write to the CTO.
    private func team() -> SessionLink {
        let members = [(ceo, "CEO"), (cto, "CTO")].map { SessionLinkMember(panelID: $0.0, sessionID: nil, provider: .claude, name: $0.1, role: "") }
        var link = SessionLink(workspaceID: UUID(), members: members, brief: "", createdAt: now)
        link.setCEO(ceo)
        link.setCTO(cto)
        return link
    }

    /// Hands out 12-hex ids in order, as the app does at random.
    private final class IDs { var next = 0; func make() -> String { next += 1; return String(format: "%012x", next) } }

    @Test func aRetriedSendIDQueuesNothingTwiceAndANewSendIDDeliversARepeat() throws {
        var link = team()
        let ids = IDs()
        let first = try link.send(from: ceo, to: "CTO", text: "Run the tests.", now: now, makeID: ids.make, sendID: "send-1")
        // The same invocation's transport retry: the messages of the first time, nothing new.
        let retried = try link.send(from: ceo, to: "CTO", text: "Run the tests.", now: now, makeID: ids.make, sendID: "send-1")
        #expect(retried.map(\.id) == first.map(\.id))
        #expect(link.log.filter { $0.kind == .message }.count == 1)
        // The same words, deliberately sent again (a new invocation): queued.
        let repeated = try link.send(from: ceo, to: "CTO", text: "Run the tests.", now: now, makeID: ids.make, sendID: "send-2")
        #expect(repeated.count == 1 && repeated[0].id != first[0].id)
        // Without a send id every call is a send of its own, equal words or not.
        _ = try link.send(from: ceo, to: "CTO", text: "Run the tests.", now: now, makeID: ids.make)
        _ = try link.send(from: ceo, to: "CTO", text: "Run the tests.", now: now, makeID: ids.make)
        #expect(link.log.filter { $0.kind == .message }.count == 4)
        #expect(link.log.filter { $0.sendID == "send-1" }.count == 1 && link.log.filter { $0.sendID == "send-2" }.count == 1)
        // Another sender's message never answers this sender's retry.
        let other = try link.send(from: cto, to: "CEO", text: "Done.", now: now, makeID: ids.make, sendID: "send-1")
        #expect(other.count == 1 && other[0].from == cto)
    }

    @Test func aSendIDIsSavedBesideTheStateAnOlderBuildReads() throws {
        var link = team()
        let message = try link.send(from: ceo, to: "CTO", text: "Check it.", now: now, makeID: { "0123456789ab" }, sendID: "send-9")[0]
        link.markSent(message.id, at: now)
        let data = try JSONEncoder().encode(try #require(link.log.first { $0.id == message.id }))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect((object["state"] as? [String: Any])?.keys.first == "sent")
        #expect(object["sendID"] as? String == "send-9")
        #expect(try JSONDecoder().decode(SessionLinkMessage.self, from: data).sendID == "send-9")
        // A message an earlier build saved, a receipt included, reads with no send id.
        var older = object
        older["sendID"] = nil
        older["receipt"] = ["received": ["at": 0]]
        let old = try JSONDecoder().decode(SessionLinkMessage.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(old.sendID == nil && old.state == .sent(at: now))
    }

    @Test func theEnvelopeCarriesTheDeliveryIDOfItsMessage() {
        let link = team()
        let message = SessionLinkMessage(id: "3f2a1b4c5d6e", kind: .message, from: ceo, to: cto, text: "Ship it.", createdAt: now)
        #expect(SessionLinkPrompt(workspaceName: "Lab").delivery(of: message, from: "CEO") == "From CEO #3f2a1b4c5d6e: Ship it.\n\nProve every fact you share. Show the check, or mark it as a guess or an unknown. No time estimates.")
        let owner = SessionLinkMessage(id: "0a0b0c0d0e0f", kind: .ownerMessage, from: nil, to: cto, text: "Status?", createdAt: now)
        #expect(SessionLinkPrompt(workspaceName: "Lab").delivery(of: owner, from: "cmux", alsoTo: ["CEO"]) == "From your user #0a0b0c0d0e0f: [also to CEO] Status?\n\n" + SessionLinkPrompt.proofReminder)
        #expect(link.log.isEmpty)
    }
}
