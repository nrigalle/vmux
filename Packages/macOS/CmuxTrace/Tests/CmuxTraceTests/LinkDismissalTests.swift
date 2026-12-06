import Foundation
import Testing
@testable import CmuxTrace

/// A member that leaves the team, who may let it go, and the levels the person gives.
@Suite("Dismissal and levels")
struct LinkDismissalTests {
    private let ceo = UUID()
    private let backend = UUID()
    private let frontend = UUID()
    private let tests = UUID()
    private let docs = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private var later: Date { now.addingTimeInterval(60) }
    private let installed: Set<String> = ["claude-opus-5-5", "gpt-6-astra", "gpt-6.1-sol"]

    private func counter(from start: Int = 0) -> () -> String {
        var next = start
        return { next += 1; return "m\(next)" }
    }

    @Test func onlyThePersonRemovesAMemberAgentsLetGo() throws {
        var link = team()
        let before = link
        let refusal = SessionLinkError.removedByOwnerOnly
        // No agent removes a member, a hire or a session the person linked (wave M: agents let go).
        for (asking, leaving) in [(backend, frontend), (ceo, tests), (tests, docs), (ceo, backend)] {
            #expect(throws: refusal) { try link.dismiss(leaving, by: .member(asking), now: later, makeID: counter()) }
        }
        #expect(link == before)
        #expect(refusal.explanation == "Only your user removes a session they linked.")
        // The person removes any member.
        let left = try link.dismiss(frontend, by: .owner, now: later, makeID: counter())
        #expect(left.name == "Frontend" && !left.isCurrent)
        _ = try link.dismiss(docs, by: .owner, now: later, makeID: counter())
        _ = try link.dismiss(tests, by: .owner, now: later, makeID: counter())
        #expect(link.currentMembers.map(\.name) == ["CEO", "Backend"])
    }

    @Test func aMemberLeavesOnceAndAnEndedTeamLosesNobody() throws {
        var link = team()
        _ = try link.dismiss(tests, by: .owner, now: later, makeID: counter())
        let once = link
        #expect(throws: SessionLinkError.alreadyLeft("Tests")) { try link.dismiss(tests, by: .owner, now: later, makeID: counter()) }
        #expect(link == once)
        link.end()
        #expect(throws: SessionLinkError.ended) { try link.dismiss(docs, by: .owner, now: later, makeID: counter()) }
    }

    private func team() -> SessionLink {
        func member(_ panel: UUID, _ name: String, supervisor: UUID? = nil, rank: SessionLinkRole? = nil, hiredAt: Date? = nil) -> SessionLinkMember {
            SessionLinkMember(panelID: panel, sessionID: nil, provider: .claude, name: name, role: "", supervisor: supervisor, rank: rank, hiredAt: hiredAt)
        }
        var link = SessionLink(workspaceID: UUID(), members: [
            member(ceo, "CEO"),
            member(backend, "Backend", rank: .cto),
            member(frontend, "Frontend"),
            member(tests, "Tests", supervisor: backend, rank: .worker, hiredAt: now),
            member(docs, "Docs", supervisor: tests, rank: .worker, hiredAt: now),
        ], brief: "", createdAt: now)
        link.setCEO(ceo)
        return link
    }

    // MARK: What leaving does

    @Test func whatWaitedForItIsCancelledAndWhatWasTypedOrSentIsKept() throws {
        var link = team()
        // Backend a technical lead here, so it writes to the worker it hired (the second lead's turn 56).
        link.setCTO(frontend)
        link.members[1].rank = .technicalLead
        let ids = counter()
        let waiting = try link.send(from: backend, to: "Tests", text: "one", now: now, makeID: ids)[0]
        let attempted = try link.send(from: backend, to: "Tests", text: "two", now: now, makeID: ids)[0]
        let submitted = try link.send(from: backend, to: "Tests", text: "three", now: now, makeID: ids)[0]
        let fromOwner = [tests, docs].map { SessionLinkMessage(id: ids(), kind: .ownerMessage, from: nil, to: $0, text: "four", createdAt: now) }
        link.log += fromOwner
        // A worker writes to no worker now (turn 56): what Tests sent, as an older file holds it.
        let fromIt = SessionLinkMessage(id: ids(), kind: .message, from: tests, to: docs, text: "eight", createdAt: now, audience: [docs])
        link.log.append(fromIt)
        for message in [attempted, submitted] {
            let marked = link.markAttempted(message.id, at: now)
            #expect(marked)
        }
        link.markSent(submitted.id, at: now)

        _ = try link.dismiss(tests, by: .owner, now: later, makeID: ids)
        func state(_ message: SessionLinkMessage) -> SessionLinkMessage.State? { link.log.first { $0.id == message.id }?.state }
        // What only waited is not sent, and says why.
        #expect(state(waiting) == .cancelled(reason: "Not sent · Tests left"))
        #expect(state(fromOwner[0]) == .cancelled(reason: "Not sent · Tests left"))
        // What was being typed, or sent, is kept as it was.
        #expect(state(attempted) == .attempted(at: now))
        #expect(state(submitted) == .sent(at: now))
        // The other recipient of the person's post still gets it, and what the member sent
        // before it left is still delivered.
        #expect(state(fromOwner[1]) == .queued)
        #expect(state(fromIt) == .queued)
        #expect(link.nextDelivery(to: docs)?.id == fromOwner[1].id)
        // Nothing more is ever delivered to it.
        #expect(link.nextDelivery(to: tests) == nil)
        #expect(SessionLink.notSentReason(for: "Tests") == "Not sent · Tests left")
    }

    // MARK: Levels the person gives

    // MARK: What hires may start with

    @Test func aTeamKeepsTheCeilingThePersonChose() throws {
        #expect(team().hirePermissions == .withoutAsking)
        let careful = SessionLink(workspaceID: UUID(), members: [], brief: "", createdAt: now, hirePermissions: .askFirst)
        #expect(careful.hirePermissions == .askFirst)
        let read = try JSONDecoder().decode(SessionLink.self, from: JSONEncoder().encode(careful))
        #expect(read.hirePermissions == .askFirst)
        #expect(SessionLinkHirePermissions.allCases == [.askFirst, .withoutAsking])
        #expect(SessionLinkHirePermissions.askFirst.rawValue == "asksFirst")
    }
}
