import Foundation
import Testing
@testable import CmuxTrace

/// The approved target design: one command that ends a step, let go and bring
/// back, outward drafts bound to one version, and the rules text R1 to R8.
@Suite("Wave M model")
struct LinkWaveMTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private let installed: Set<String> = ["gpt-6.1-sol"]

    /// Message ids "m1", "m2"... in order.
    private func counter() -> () -> String {
        var next = 0
        return { next += 1; return "m\(next)" }
    }

    /// Schedules, starts and completes a hire by `hirer`, returning the new member's panel. Its
    /// role is "Export" for a lead and "Tests" for a worker.
    private func hire(_ name: String, rank: SessionLinkRole, role: String? = nil, by hirer: UUID, in link: inout SessionLink) throws -> UUID {
        let request = try schedule(name, rank: rank, role: role, by: hirer, in: &link)
        _ = try link.beginHire(requestID: request, now: now)
        let panel = UUID()
        _ = try link.completeHire(requestID: request, panelID: panel, sessionID: SessionID(storageKey: "s-\(name)"), now: now, makeID: counter()) { _, _ in "Hello." }
        return panel
    }

    /// Schedules a hire by `hirer` without starting it, returning its request id.
    private func schedule(_ name: String, rank: SessionLinkRole, role: String? = nil, by hirer: UUID, in link: inout SessionLink) throws -> String {
        let wanted = SessionLinkHire(
            name: name, rank: rank, provider: .codex, model: "gpt-6.1-sol", effort: "high", role: role ?? (rank == .worker ? "Tests" : "Export")
        )
        let request = "r-\(name)"
        _ = try link.scheduleHire(wanted, by: hirer, requestID: request, installedModels: installed, now: now)
        return request
    }

    private func team(withCTO: Bool = true) -> SessionLink {
        var link = SessionLink(
            workspaceID: UUID(),
            members: [
                SessionLinkMember(panelID: ceo, sessionID: nil, provider: .codex, name: "CEO", role: ""),
                SessionLinkMember(panelID: cto, sessionID: nil, provider: .claude, name: "CTO", role: "")
            ],
            brief: "Ship the CSV export.", createdAt: now
        )
        link.setCEO(ceo)
        if withCTO { link.setCTO(cto) }
        link.log = []
        return link
    }

    // MARK: Ending a step

    // MARK: Let go and bring back

    // MARK: Drafts

    // MARK: Pause, and what an earlier build left waiting

    @Test func resumingTellsNobody() {
        var link = team()
        link.pause(.byPerson, now: now)
        link.resume(now: now)
        #expect(link.isActive && link.log.isEmpty)
    }

    @Test func aLoadCancelsTheNoticesThisBuildNoLongerSends() {
        var link = team()
        let retired = SessionLinkMessage(id: "n1", kind: .notice, from: nil, to: cto, text: "Message delivery resumed. Pausing delivery changes no plan decision.", createdAt: now)
        let kept = SessionLinkMessage(id: "n2", kind: .message, from: ceo, to: cto, text: "Message delivery resumed. Pausing delivery changes no plan decision.", createdAt: now)
        link.log = [retired, kept]
        link.retireNoticesOfAnEarlierBuild()
        #expect(link.log[0].state == .cancelled(reason: SessionLink.retiredNoticeReason))
        #expect(link.log[1].isPending)
    }

    /// A queued automatic check or notice with unsupported text is
    /// never typed.
    @Test func aLoadCancelsTheMonitorsQueuedChecksAndNotices() {
        var link = team()
        link.log = [
            "From cmux: Regular check on your workers: one needs a look.\n- Tests: stopped at 13 Oct 2026 at 14:05 and has not told you whether it is done or stuck.",
            "From cmux: Tests has not started after 60 s; check its pane, it may be waiting on a prompt.",
            "From cmux: A message for Tests has waited 2 min: Tests has a question or an approval open in its terminal, and only your user can answer it there. The message is typed once it is answered.",
        ].enumerated().map { SessionLinkMessage(id: "n\($0.offset)", kind: .notice, from: nil, to: cto, text: $0.element, createdAt: now) }
        link.retireNoticesOfAnEarlierBuild()
        #expect(link.log.allSatisfy { $0.state == .cancelled(reason: SessionLink.retiredNoticeReason) })
    }

    // MARK: Names

    @Test func aProjectNameIsNormalizedNeverRefused() {
        #expect(SessionLinkProjectName.suggested(from: "my_proj!", taken: []) == "my-proj")
        #expect(SessionLinkProjectName.suggested(from: "___", taken: []) == "Team")
        #expect(SessionLinkProjectName.suggested(from: "Lab", taken: ["lab"]) == "Lab-2")
    }

    // MARK: Turn 68 review

    // MARK: Turn 69 review

    // MARK: Rules text

}
