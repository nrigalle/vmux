import Foundation
import Testing
@testable import CmuxTrace

/// What a member carries since teams hire (its color, when it was hired, when it left, what it
/// runs), and what a member that left can no longer do.
@Suite("Team members")
struct LinkMembersTests {
    private let alpha = UUID()
    private let bravo = UUID()
    private let charlie = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    private func member(_ panelID: UUID, _ name: String, colorIndex: Int = 0) -> SessionLinkMember {
        SessionLinkMember(panelID: panelID, sessionID: nil, provider: .claude, name: name, role: "", supervisor: panelID == alpha ? nil : alpha, rank: panelID == alpha ? .technicalLead : .worker, colorIndex: colorIndex)
    }

    private func link() -> SessionLink {
        SessionLink(workspaceID: UUID(), members: [member(alpha, "Alpha"), member(bravo, "Bravo"), member(charlie, "Charlie")], brief: "", createdAt: now)
    }

    /// The team once Bravo left it.
    private func linkWithoutBravo() -> SessionLink {
        var link = link()
        link.members[1].leftAt = now
        return link
    }

    private func counter() -> () -> String {
        var next = 0
        return { next += 1; return "m\(next)" }
    }

    // MARK: Colors

    @Test func theMembersOfANewTeamGetTheirPlaceAsTheirColor() {
        #expect(link().members.map(\.colorIndex) == [0, 1, 2])
        // Colors given by whoever starts the team are kept.
        let chosen = SessionLink(workspaceID: UUID(), members: [member(alpha, "Alpha", colorIndex: 4), member(bravo, "Bravo", colorIndex: 2)], brief: "", createdAt: now)
        #expect(chosen.members.map(\.colorIndex) == [4, 2])
    }

    @Test func aMemberReadFromAFileThatKeptNoColorGetsItsPlace() throws {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(link())) as? [String: Any])
        var members = try #require(object["members"] as? [[String: Any]])
        // As an earlier layout wrote them: no color at all.
        for index in members.indices { members[index]["colorIndex"] = nil }
        object["members"] = members
        let older = try JSONDecoder().decode(SessionLink.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(older.members.map(\.colorIndex) == [0, 1, 2])

        // A color that was saved is kept, whatever the member's place.
        members[0]["colorIndex"] = 7
        members[2]["colorIndex"] = 3
        object["members"] = members
        let mixed = try JSONDecoder().decode(SessionLink.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(mixed.members.map(\.colorIndex) == [7, 1, 3])
    }

    @Test func theNextColorIsOneNoMemberHasWhileThereIsOne() {
        var link = link()
        #expect(link.nextColorIndex() == 3)
        // A member that left keeps its color on what it wrote: it is not given again while
        // another is free.
        link.members.append(member(UUID(), "Delta", colorIndex: 3))
        link.members[3].leftAt = now
        #expect(link.nextColorIndex() == 4)
        // Every color is taken by a member of the team: the one fewest of them have, and among
        // those the one fewest members ever had.
        for color in 4..<SessionLink.memberColorCount { link.members.append(member(UUID(), "M\(color)", colorIndex: color)) }
        #expect(link.currentMembers.count == 9)
        #expect(link.nextColorIndex() == 3)
        link.members.append(member(UUID(), "Echo", colorIndex: 3))
        #expect(link.nextColorIndex() == 0)
    }

    // MARK: What a member carries

    @Test func aHireKeepsWhatItWasStartedWithThroughASave() throws {
        var hire = SessionLinkMember(
            panelID: bravo, sessionID: SessionID(provider: .codex, nativeID: "019f"), provider: .codex, name: "Tests", role: "Covers the export.",
            supervisor: alpha, rank: .worker, colorIndex: 6, hiredAt: now, model: "gpt-6.1-sol", effort: "high", hireRequestID: "r-1"
        )
        #expect(hire.isHire && hire.isCurrent)
        hire.leftAt = now.addingTimeInterval(60)
        #expect(!hire.isCurrent)
        let again = try JSONDecoder().decode(SessionLinkMember.self, from: JSONEncoder().encode(hire))
        #expect(again == hire)
    }

    // MARK: A member that left

    @Test func aMemberThatLeftIsInNoListOfCurrentMembersAndKeepsItsName() {
        let link = linkWithoutBravo()
        #expect(link.currentMembers.map(\.name) == ["Alpha", "Charlie"])
        #expect(link.members.count == 3)
        // What it wrote still finds its name and color; nothing takes it for a member.
        #expect(link.member(inPanel: bravo)?.name == "Bravo")
        #expect(link.currentMember(inPanel: bravo) == nil)
        #expect(link.currentMember(inPanel: alpha)?.name == "Alpha")
        #expect(link.member(named: "Bravo") == nil)
        #expect(link.member(named: "charlie")?.panelID == charlie)
    }

    @Test func aMemberThatLeftNeitherSendsNorIsWrittenTo() throws {
        var link = linkWithoutBravo()
        let ids = counter()
        #expect(throws: SessionLinkError.alreadyLeft("Bravo")) { try link.send(from: bravo, to: "Alpha", text: "hello", now: now, makeID: ids) }
        #expect(throws: SessionLinkError.alreadyLeft("Bravo")) { try link.send(from: alpha, to: "Bravo", text: "hello", now: now, makeID: ids) }
        #expect(throws: SessionLinkError.alreadyLeft("Bravo")) { try link.send(from: bravo, to: "@owner", text: "hello", now: now, makeID: ids) }
        // Everyone is everyone in the team now.
        #expect(try link.send(from: alpha, to: "all", text: "status", now: now, makeID: ids).map(\.to) == [charlie])
        #expect(link.log.allSatisfy { $0.to != bravo && $0.from != bravo })
    }

}
