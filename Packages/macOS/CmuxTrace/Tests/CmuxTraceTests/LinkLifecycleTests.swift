import Foundation
import Testing
@testable import CmuxTrace

@Suite("Team lifecycle: saved teams and explicit launches")
struct LinkLifecycleTests {
    /// Every supported earlier layout keeps its decoded members, conversations and messages.
    @Test(arguments: [LinkFileFixtures.versionOne, LinkFileFixtures.versionTwo, LinkFileFixtures.versionTwoWithHubFields,
                      LinkFileFixtures.versionThree, LinkFileFixtures.versionFour, LinkFileFixtures.versionFive,
                      LinkFileFixtures.versionSix, LinkFileFixtures.versionSeven, LinkFileFixtures.versionSevenFromVmux])
    func earlierTeamsRoundTrip(_ text: String) throws {
        let decoded = try JSONDecoder().decode(SessionLinkDocument.self, from: Data(text.utf8))
        let bytes = try JSONEncoder().encode(SessionLinkDocument(links: decoded.links))
        let restored = try JSONDecoder().decode(SessionLinkDocument.self, from: bytes)
        #expect(restored.links == decoded.links)
        let object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let links = try #require(object["links"] as? [[String: Any]])
        #expect(links.allSatisfy { $0["ownerName"] == nil && $0["ownerAliases"] == nil })
        for member in links.flatMap({ $0["members"] as? [[String: Any]] ?? [] }) {
            #expect(member["requestedRights"] == nil && member["isUnderPersonControl"] == nil)
            if let parking = member["parking"] as? [String: Any] {
                #expect(parking["checkpoint"] == nil && parking["stoppingSince"] == nil && parking["returnsAfterStop"] == nil)
            }
        }
    }

    /// Retired name inference loads as ignored data and is never saved again.
    @Test func legacyOwnerNamesAreIgnored() throws {
        let link = SessionLink(workspaceID: UUID(), members: [], brief: "", createdAt: Date())
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(link)) as? [String: Any])
        object["ownerName"] = "Old name"
        object["ownerAliases"] = ["Old alias"]
        let decoded = try JSONDecoder().decode(SessionLink.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded == link)
        let saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
        #expect(saved["ownerName"] == nil && saved["ownerAliases"] == nil)
    }

    /// Any recorded bypass wins; an unrecorded team keeps the new-team default.
    @Test(arguments: [[SessionLinkRights.withoutAsking], [], [.asksFirst]])
    func legacyLaunchModeUsesAllRecordedMembers(_ rights: [SessionLinkRights]) throws {
        let ceo = SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .codex, name: "CEO", role: "")
        var members = [ceo]
        for (index, right) in rights.enumerated() {
            var member = SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: "Hire \(index)", role: "")
            member.rights = right
            members.append(member)
        }
        var link = SessionLink(workspaceID: UUID(), members: members, brief: "", createdAt: Date())
        link.setCEO(ceo.panelID)
        var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(link)) as? [String: Any])
        saved["launchMode"] = nil
        saved["hirePermissions"] = "likeOwnSessions"
        let decoded = try JSONDecoder().decode(SessionLink.self, from: JSONSerialization.data(withJSONObject: saved))
        let expected: SessionLinkRights = rights.contains(.withoutAsking) || rights.isEmpty ? .withoutAsking : .asksFirst
        #expect(decoded.hirePermissions.rights == expected)
        #expect(decoded.members == link.members)
    }

    /// Legacy parking keeps the conversation and discards inferred checkpoints and return plans.
    @Test(arguments: ["parked", "lettingGo", "bringingBack", "awaitingAgreement"])
    func legacyParkingKeepsItsConversation(_ phase: String) throws {
        let session = SessionID(provider: .claude, nativeID: "saved-conversation")
        let parking = SessionLinkParking(phase: .parked, by: nil, why: nil, sessionID: session, at: Date())
        var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(parking)) as? [String: Any])
        saved["phase"] = phase
        saved["checkpoint"] = "retired"
        saved["returnsAfterStop"] = true
        let decoded = try JSONDecoder().decode(SessionLinkParking.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(decoded.sessionID == session)
        #expect(decoded.phase == ((phase == "lettingGo" || phase == "bringingBack") ? .failed : .parked))
    }
    /// An earlier build's saved pause and cause survive the app's restore path.
    @Test(arguments: [SessionLink.PauseReason.byPerson, .memberClosed, .messageLimit])
    @MainActor func savedPausesStayPaused(_ reason: SessionLink.PauseReason) {
        var team = SessionLink(workspaceID: UUID(), members: [], brief: "", createdAt: .distantPast)
        team.pause(reason, now: Date(timeIntervalSince1970: 100))
        let restored = TraceLinksModel.restored([team])
        #expect(restored.first?.state == team.state)
        #expect(restored.first?.pauses == team.pauses)
    }

}
