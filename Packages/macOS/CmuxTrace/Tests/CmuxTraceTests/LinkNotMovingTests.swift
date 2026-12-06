import Foundation
import Testing
@testable import CmuxTrace

/// The "not moving" alert: one per workspace, only when no agent of its
/// teams runs a turn, raised after a short delay and cleared as soon as one runs again.
@Suite("Not moving alert")
struct LinkNotMovingTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let start = Date(timeIntervalSince1970: 1_900_000_000)

    /// A two-seat team in its own workspace.
    private func team(workspace: UUID = UUID()) -> SessionLink {
        let members = [(ceo, "Alice"), (cto, "Bob")].map { SessionLinkMember(panelID: $0.0, sessionID: nil, provider: .claude, name: $0.1, role: "") }
        var link = SessionLink(workspaceID: workspace, members: members, brief: "", createdAt: start)
        link.setCEO(ceo)
        link.setCTO(cto)
        return link
    }

    @Test func aTeamIsNotMovingOnlyWhenNoMemberRunsATurn() {
        var link = team()
        let idle: (UUID) -> SessionLinkMemberSight? = { _ in .stopped(since: self.start) }
        #expect(link.isNotMoving(sight: idle))
        // One member at work is enough to be moving.
        #expect(!link.isNotMoving(sight: { $0 == self.cto ? .working(since: self.start) : .stopped(since: self.start) }))
        // Waiting on the person, failed, gone or never looked at: none of them runs a turn.
        let held: [UUID: SessionLinkMemberSight] = [ceo: .stopped(since: start, personWait: .approval), cto: .exited(since: .distantPast)]
        #expect(link.isNotMoving(sight: { held[$0] }))
        #expect(link.isNotMoving(sight: { _ in nil }))
        // A paused team is the person's own choice, not a stall.
        link.pause(.byPerson, now: start)
        #expect(!link.isNotMoving(sight: idle))
    }

    /// One look of the alerts, `seconds` after the start: what it raises and what it clears.
    private func look(_ alerts: inout SessionLinkNotMovingAlerts, _ notMoving: [UUID: Bool], at seconds: Double) -> (raise: [UUID], clear: [UUID]) {
        alerts.update(notMoving: notMoving, now: start.addingTimeInterval(seconds))
    }

    @Test func oneAlertPerWorkspaceAfterTheDelayClearedWhenOneRunsAgain() {
        var alerts = SessionLinkNotMovingAlerts(delay: 60)
        let workspace = UUID()
        let none: [UUID] = []
        let first = look(&alerts, [workspace: true], at: 0)
        let almost = look(&alerts, [workspace: true], at: 59)
        let raised = look(&alerts, [workspace: true], at: 60)
        #expect(first.raise == none && almost.raise == none && raised.raise == [workspace])
        // Raised once: later looks say nothing new.
        let later = look(&alerts, [workspace: true], at: 600)
        #expect(later.raise == none && later.clear == none)
        // An agent runs again: the alert clears, once, and the clock starts over.
        let moving = look(&alerts, [workspace: false], at: 601)
        let idleAgain = look(&alerts, [workspace: true], at: 602)
        let raisedAgain = look(&alerts, [workspace: true], at: 662)
        #expect(moving.clear == [workspace] && idleAgain.raise == none && raisedAgain.raise == [workspace])
        // Its team ended or paused: the workspace leaves the verdicts and its alert clears.
        let gone = look(&alerts, [:], at: 700)
        #expect(gone.clear == [workspace])
        #expect(alerts.raised.isEmpty)
    }

    @Test func aBriefMomentWithEveryoneIdleRaisesNothing() {
        var alerts = SessionLinkNotMovingAlerts(delay: 60)
        let workspace = UUID()
        _ = look(&alerts, [workspace: true], at: 0)
        _ = look(&alerts, [workspace: false], at: 2)
        let after = look(&alerts, [workspace: true], at: 61)
        #expect(after.raise.isEmpty)
        #expect(alerts.raised.isEmpty)
    }

    @Test func aWorkspaceIsNotMovingOnlyWhenEveryActiveTeamThereIsNot() {
        let shared = UUID()
        let first = team(workspace: shared)
        var second = team(workspace: shared)
        let other = UUID()
        second.members = [SessionLinkMember(panelID: other, sessionID: nil, provider: .codex, name: "Carol", role: "")]
        let sights: [UUID: SessionLinkMemberSight] = [ceo: .stopped(since: start), cto: .stopped(since: start), other: .working(since: start)]
        #expect(SessionLinkNotMovingAlerts.verdicts(of: [first, second], sight: { sights[$0] }) == [shared: false])
        #expect(SessionLinkNotMovingAlerts.verdicts(of: [first], sight: { sights[$0] }) == [shared: true])
    }
}
