import Foundation
import Testing
@testable import CmuxTrace

/// Wave M, M4: a parked member whose pane was closed comes back in a new pane, and the team
/// follows it there whole.
@Suite("Wave M: a parked member moves to a new pane")
struct LinkMoveTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    private func counter() -> () -> String {
        var next = 0
        return { next += 1; return "x\(next)" }
    }

    private func hire(_ name: String, rank: SessionLinkRole, by hirer: UUID, in link: inout SessionLink) throws -> UUID {
        let wanted = SessionLinkHire(name: name, rank: rank, provider: .claude, model: "claude-opus-5-5", effort: "high", role: rank == .worker ? "Tests" : "Export")
        let request = "r-\(name)"
        _ = try link.scheduleHire(wanted, by: hirer, requestID: request, installedModels: ["claude-opus-5-5"], now: now)
        _ = try link.beginHire(requestID: request, now: now)
        let panel = UUID()
        _ = try link.completeHire(requestID: request, panelID: panel, sessionID: SessionID(storageKey: "s-\(name)"), now: now, makeID: counter()) { _, _ in "Hello." }
        return panel
    }

    @Test func onlyAParkedMemberMovesAndOnlyToAFreePane() throws {
        var (link, lead, worker) = try team()
        // On the team: refused.
        #expect(throws: SessionLinkError.refused(SessionLink.moveRefusal)) { try link.moveMember(lead, to: UUID()) }
        // A seat is never parked, so never moved.
        #expect(throws: SessionLinkError.refused(SessionLink.moveRefusal)) { try link.moveMember(cto, to: UUID()) }
        try link.letGo(lead, by: .member(cto), why: nil, now: now)
        // To a pane another member holds: refused, nothing changed.
        #expect(throws: SessionLinkError.refused(SessionLink.moveRefusal)) { try link.moveMember(lead, to: worker) }
        #expect(link.member(inPanel: lead)?.isCurrent == true)
    }

    @MainActor
    @Test func theModelSavesTheMoveBeforeItAnswers() throws {
        let directory = try TestDirectory()
        let file = directory.url.appendingPathComponent("links.json")
        let model = TraceLinksModel(fileURL: file)
        let lead = UUID()
        let members = [
            SessionLinkMember(panelID: ceo, sessionID: nil, provider: .codex, name: "CEO", role: ""),
            SessionLinkMember(panelID: lead, sessionID: SessionID(storageKey: "s-lead"), provider: .claude, name: "Lead", role: ""),
        ]
        let linkID = try model.create(workspaceID: UUID(), workspaceName: "w", members: members, brief: "")
        try model.letGo(lead, by: .owner, why: nil)
        let pane = UUID()
        try model.moveMember(lead, to: pane)
        let again = TraceLinksModel(fileURL: file)
        #expect(again.link(linkID)?.member(inPanel: pane)?.name == "Lead")
        #expect(again.link(linkID)?.member(inPanel: lead) == nil)
    }
    private func team() throws -> (link: SessionLink, lead: UUID, worker: UUID) {
        var link = SessionLink(
            workspaceID: UUID(),
            members: [
                SessionLinkMember(panelID: ceo, sessionID: nil, provider: .codex, name: "CEO", role: ""),
                SessionLinkMember(panelID: cto, sessionID: nil, provider: .claude, name: "CTO", role: "")
            ],
            brief: "Ship the CSV export.", createdAt: now
        )
        link.setCEO(ceo)
        link.setCTO(cto)
        let lead = try hire("Lead", rank: .technicalLead, by: ceo, in: &link)
        let worker = try hire("Tests", rank: .worker, by: lead, in: &link)
        return (link, lead, worker)
    }
}
