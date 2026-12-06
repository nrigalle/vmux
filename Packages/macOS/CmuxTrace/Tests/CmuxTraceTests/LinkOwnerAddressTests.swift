import Foundation
import Testing
@testable import CmuxTrace

/// Who writes to the person: the CEO, and any other member only to answer a message the person
/// sent it.
@Suite("Writing to the person")
struct LinkOwnerAddressTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let lead = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    /// The CEO, the CTO and one technical lead.
    private func team() -> SessionLink {
        var members = [(ceo, "Alice"), (cto, "Bob"), (lead, "Kernels")].map {
            SessionLinkMember(panelID: $0.0, sessionID: nil, provider: .claude, name: $0.1, role: "")
        }
        members[2].rank = .technicalLead
        var link = SessionLink(workspaceID: UUID(), members: members, brief: "", createdAt: now)
        link.setCEO(ceo)
        link.setCTO(cto)
        return link
    }

    @Test func onlyTheCEOWritesToThePersonUnprompted() throws {
        var link = team()
        let sent = try link.send(from: ceo, to: "@owner", text: "The plan is ready.", now: now, makeID: { "000000000001" })
        #expect(sent.count == 1 && sent[0].isToOwner)
        #expect(throws: SessionLinkError.ownerThroughCEO(ceo: "Alice")) {
            _ = try link.send(from: lead, to: "@owner", text: "Hello.", now: now, makeID: { "000000000002" })
        }
    }

    @Test func aMemberThePersonWroteToMayAnswerThem() throws {
        var link = team()
        link.log.append(SessionLinkMessage(id: "0000000000aa", kind: .ownerMessage, from: nil, to: lead, text: "How is it going?", createdAt: now))
        let answer = try link.send(from: lead, to: "@owner", text: "Two tests are left.", now: now, makeID: { "000000000003" })
        #expect(answer.count == 1 && answer[0].isToOwner && answer[0].from == lead)
        // The person wrote to the lead, not to the CTO: the CTO still goes through the CEO.
        #expect(throws: SessionLinkError.ownerThroughCEO(ceo: "Alice")) {
            _ = try link.send(from: cto, to: "@owner", text: "Me too.", now: now, makeID: { "000000000004" })
        }
    }

    /// A message the person wrote that was cancelled never reached the member: it gives no right
    /// to write to them.
    @Test func aCancelledMessageFromThePersonGivesNoRightToAnswer() throws {
        var link = team()
        link.log.append(SessionLinkMessage(id: "0000000000bb", kind: .ownerMessage, from: nil, to: lead, text: "Stop that.",
                                           createdAt: now, state: .cancelled(reason: "The team ended.")))
        #expect(throws: SessionLinkError.ownerThroughCEO(ceo: "Alice")) {
            _ = try link.send(from: lead, to: "@owner", text: "Stopped.", now: now, makeID: { "000000000005" })
        }
    }
}
