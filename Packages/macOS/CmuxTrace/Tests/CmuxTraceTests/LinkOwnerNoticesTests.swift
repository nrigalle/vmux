import Foundation
import Testing
@testable import CmuxTrace

/// A team member's turn end never notifies the person;
/// a wait in a member's terminal does; a failure goes to the member's supervisor.
@Suite("Owner notices from team members")
struct LinkOwnerNoticesTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let lead = UUID()
    private let worker = UUID()
    private let start = Date(timeIntervalSince1970: 1_900_000_000)

    /// The four levels in their normal line: CEO, CTO, a technical lead and its worker.
    private func team() -> SessionLink {
        var members = [(ceo, "Tower", SessionProvider.codex), (cto, "Bob", .claude), (lead, "Kernels", .claude), (worker, "Tests", .codex)].map {
            SessionLinkMember(panelID: $0.0, sessionID: nil, provider: $0.2, name: $0.1, role: "")
        }
        members[2].rank = .technicalLead
        members[3].rank = .worker
        members[3].supervisor = lead
        var link = SessionLink(workspaceID: UUID(), members: members, brief: "", createdAt: start)
        link.setCEO(ceo)
        link.setCTO(cto)
        return link
    }

    private var everyone: [UUID] { [ceo, cto, lead, worker] }

    @Test func memberTurnEndsNeverNotifyAndOnePlantedPromptDoes() {
        let link = team()
        // Many turn ends across the whole team, then one permission prompt in the worker's terminal.
        var signals: [(SessionLinkAgentSignal, UUID)] = (0..<25).flatMap { _ in everyone.map { (.turnEnded, $0) } }
        signals.append((.waitingInTerminal, worker))
        let notified = signals.filter { link.notifiesOwner(of: $0.0, fromPanel: $0.1) }
        #expect(notified.count == 1)
        #expect(notified.first?.1 == worker)
    }

    @Test func aWaitInAnyMembersTerminalNotifies() {
        let link = team()
        for panel in everyone {
            #expect(link.notifiesOwner(of: .waitingInTerminal, fromPanel: panel))
        }
    }

    @Test func aFailureGoesToTheSupervisorAndOnlyTheCEOsReachesThePerson() {
        let link = team()
        #expect(!link.notifiesOwner(of: .failed, fromPanel: worker))
        #expect(!link.notifiesOwner(of: .failed, fromPanel: lead))
        #expect(!link.notifiesOwner(of: .failed, fromPanel: cto))
        #expect(link.notifiesOwner(of: .failed, fromPanel: ceo))
    }

    @Test func aWorkerWhoseLeadLeftReportsToThePerson() {
        var link = team()
        link.members[2].leftAt = start
        // Nobody above it in the team: its failure is the person's to see.
        #expect(link.notifiesOwner(of: .failed, fromPanel: worker))
        #expect(!link.notifiesOwner(of: .turnEnded, fromPanel: worker))
    }

    @Test func aPausedTeamIsStillATeam() {
        var link = team()
        link.pause(.byPerson, now: start)
        #expect(!link.notifiesOwner(of: .turnEnded, fromPanel: ceo))
        #expect(!link.notifiesOwner(of: .failed, fromPanel: worker))
    }

    @Test(arguments: SessionLinkAgentSignal.allCases)
    func plainTerminalsKeepEveryNotification(signal: SessionLinkAgentSignal) {
        // A terminal of no team, a member that left, a team that ended: plain cmux behavior.
        let link = team()
        #expect(link.notifiesOwner(of: signal, fromPanel: UUID()))
        var left = team()
        left.members[3].leftAt = start
        #expect(left.notifiesOwner(of: signal, fromPanel: worker))
        var ended = team()
        ended.state = .ended
        #expect(ended.notifiesOwner(of: signal, fromPanel: ceo))
    }

    @Test func onlyTheCEOsOwnPushReachesThePerson() {
        // A push the agent sends itself goes up the team like any report, but from the CEO.
        let link = team()
        #expect(link.notifiesOwner(of: .message, fromPanel: ceo))
        for panel in [cto, lead, worker] {
            #expect(!link.notifiesOwner(of: .message, fromPanel: panel))
        }
    }
}
