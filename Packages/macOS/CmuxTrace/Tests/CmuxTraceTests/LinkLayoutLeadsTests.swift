import Foundation
import Testing
@testable import CmuxTrace

/// Turn 68 review (layout, P2): a let-go (parked) lead holds no row of the leads' column, so it
/// is no anchor for the next lead; the lead panels a closed row is evened against come from the
/// team itself, so they survive a relaunch and follow a member moved to a new pane.
@Suite("Team layout: active and parked leads")
struct LinkLayoutLeadsTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    private func counter() -> () -> String {
        var next = 0
        return { next += 1; return "y\(next)" }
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

    @Test func onlyTechnicalLeadsAreLeadPanels() throws {
        let (link, first, second, _) = try team()
        #expect(link.leadPanels == [first, second])
        #expect(link.activeLeadPanels == [first, second])
    }

    @Test func aParkedLeadHoldsNoRowButStaysALeadPanel() throws {
        var (link, first, second, _) = try team()
        try link.letGo(second, by: .member(cto), why: nil, now: now)
        link.confirmLetGo(second, now: now)

        #expect(link.activeLeadPanels == [first])
        // Its pane closing must still even the rows it leaves.
        #expect(link.leadPanels == [first, second])
    }

    @Test func aLeadBroughtBackInANewPaneIsALeadThereAgain() throws {
        var (link, first, second, _) = try team()
        try link.letGo(second, by: .member(cto), why: nil, now: now)
        link.confirmLetGo(second, now: now)
        try link.bringBack(second, by: .owner, now: now)
        let pane = UUID()
        try link.moveMember(second, to: pane)
        link.confirmBroughtBack(pane, now: now)

        #expect(link.activeLeadPanels == [first, pane])
        #expect(link.leadPanels == [first, pane])
    }
    private func team() throws -> (link: SessionLink, first: UUID, second: UUID, worker: UUID) {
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
        let first = try hire("Lead", rank: .technicalLead, by: ceo, in: &link)
        let second = try hire("Second", rank: .technicalLead, by: ceo, in: &link)
        let worker = try hire("Tests", rank: .worker, by: first, in: &link)
        return (link, first, second, worker)
    }
}

