import Foundation
import Testing
@testable import CmuxTrace

/// Hiring in a team: who may, what is checked, and the three steps of a hire (written down,
/// started, a member), with what a failure leaves.
@Suite("Hiring")
struct LinkHiringTests {
    private let ceo = UUID()
    private let backend = UUID()
    private let frontend = UUID()
    private let tests = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private let installed: Set<String> = ["claude-opus-5-5", "gpt-6-astra", "gpt-6.1-sol"]

    /// A team of four: its CEO; Backend, the CTO; a session the person linked and gave no
    /// level; and a worker. The step's team is agreed, with room to spare: the seats hire technical
    /// leads, and those leads their workers.
    private func team() -> SessionLink {
        var link = SessionLink(workspaceID: UUID(), members: [
            SessionLinkMember(panelID: ceo, sessionID: nil, provider: .claude, name: "CEO", role: ""),
            SessionLinkMember(panelID: backend, sessionID: nil, provider: .codex, name: "Backend", role: "", rank: .cto),
            SessionLinkMember(panelID: frontend, sessionID: nil, provider: .claude, name: "Frontend", role: ""),
            SessionLinkMember(panelID: tests, sessionID: nil, provider: .claude, name: "Tests", role: "", supervisor: backend, rank: .worker),
        ], brief: "Ship the CSV export.", createdAt: now)
        link.setCEO(ceo)
        link.setCTO(backend)

        return link
    }

    /// A technical lead for a part of the plan, the hire the seats make.
    private func technicalLead(_ name: String = "Review") -> SessionLinkHire {
        SessionLinkHire(
            name: name, rank: .technicalLead, provider: .codex, model: "gpt-6.1-sol", effort: "high", role: "Reviews the export.", task: "Review the endpoint.")
    }

    /// A worker a technical lead asks for.
    private func worker(_ name: String = "Lint") -> SessionLinkHire {
        SessionLinkHire(name: name, rank: .worker, provider: .codex, model: "gpt-6.1-sol", effort: "high", role: "Checks the style.")
    }

    private func counter() -> () -> String {
        var next = 0
        return { next += 1; return "m\(next)" }
    }

    /// Schedules a hire and makes it a member in a new terminal.
    @discardableResult
    private func hire(_ hire: SessionLinkHire, by hirer: UUID, requestID: String, in link: inout SessionLink, at date: Date? = nil) throws -> SessionLinkMember {
        _ = try link.scheduleHire(hire, by: hirer, requestID: requestID, installedModels: installed, now: date ?? now)
        return try link.completeHire(requestID: requestID, panelID: UUID(), sessionID: nil, now: date ?? now, makeID: SessionLink.randomReference) { member, reference in
            "AGENTS cmux #\(reference): You are \"\(member.name)\"."
        }
    }

    // MARK: Who may hire

    /// A hire gets its assignment once, preserving either launch path's delivery state.
    @Test func aHiresIntroductionContainsItsAssignmentWithoutADuplicateSend() throws {
        for atLaunch in [false, true] {
            var link = team()
            let assignment = technicalLead()
            _ = try link.scheduleHire(assignment, by: ceo, requestID: "first-task", installedModels: installed, now: now)
            let panel = UUID()
            let given = atLaunch ? SessionLinkLaunchIntroduction(reference: "launch-task", text: assignment.task) : nil
            let member = try link.completeHire(requestID: "first-task", panelID: panel, sessionID: nil, now: now, makeID: counter(), introducedAtLaunch: given) { _, _ in assignment.task }
            let introduction = try #require(link.log.first { $0.to == member.panelID && $0.kind == .introduction })
            #expect(introduction.text == assignment.task && introduction.from == nil)
            #expect(link.log.filter { $0.to == panel }.count == 1)
            #expect(introduction.state == .queued)
            _ = try link.send(from: panel, to: "Backend", text: "Done", now: now, makeID: counter())
        }
    }

    // MARK: The check

    // MARK: Written down first

    @Test func askedTwiceUnderTheSameRequestItIsOneHire() throws {
        var link = team()
        let first = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        let again = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now.addingTimeInterval(30))
        #expect(again == first)
        #expect(link.pendingHires.count == 1)
        // The same request for another hire is a mistake, not a second hire.
        #expect(throws: SessionLinkError.mayNotHire("That request was already used for another hire.")) {
            try link.scheduleHire(technicalLead("Other"), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        }
        // Once it is a member the same request is told so, and nothing is scheduled.
        let member = try link.completeHire(requestID: "r-1", panelID: UUID(), sessionID: nil, now: now, makeID: counter()) { _, reference in "intro #\(reference)" }
        #expect(throws: SessionLinkError.alreadyHired("Review")) {
            try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        }
        #expect(link.pendingHires.isEmpty)
        #expect(link.currentMembers.last == member)
    }

    // MARK: Started, then a member

    @Test func aHireThatFailsHoldsNoPlaceAndNeverBecomesAMember() throws {
        var link = team()
        _ = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        _ = try link.beginHire(requestID: "r-1")
        let recorded = link.failHire(requestID: "r-1", reason: "The terminal could not be opened.")
        let failed = try #require(recorded)
        // Failing twice keeps the first reason.
        let failedAgain = link.failHire(requestID: "r-1", reason: "Something else.")
        #expect(failedAgain == failed)
        #expect(failed.state == .failed(reason: "The terminal could not be opened."))
        #expect(failed.isFailed)
        // It stays, to be shown as failed with its reason, never as a member.
        #expect(link.pendingHires == [failed])
        #expect(link.currentMembers.count == 4)
        #expect(throws: SessionLinkError.mayNotHire("That hire failed: The terminal could not be opened.")) {
            try link.completeHire(requestID: "r-1", panelID: UUID(), sessionID: nil, now: now, makeID: counter()) { _, _ in "" }
        }
        #expect(throws: SessionLinkError.self) { try link.beginHire(requestID: "r-1") }
        // Asked again under the same request, the answer is that failure.
        let asked = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        #expect(asked == failed)

        // Its place and its name are free: the same hire under a new request takes them, and
        // the failed one is gone.
        let retry = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-2", installedModels: installed, now: now)
        #expect(link.pendingHires == [retry])
        // A failure of a request nobody knows changes nothing; a failed hire can be put away.
        let unknown = link.failHire(requestID: "nobody", reason: "x")
        let forgottenWhileOpen = link.forgetHire(requestID: "r-2")
        #expect(unknown == nil && !forgottenWhileOpen)
        #expect(link.pendingHires == [retry])
        link.failHire(requestID: "r-2", reason: "No memory left.")
        let forgotten = link.forgetHire(requestID: "r-2")
        #expect(forgotten && link.pendingHires.isEmpty)
    }

    @Test func aHireThatIsNotWrittenDownCannotBeStartedOrCompleted() {
        var link = team()
        let before = link
        #expect(throws: SessionLinkError.mayNotHire("No hire is waiting under that request.")) { try link.beginHire(requestID: "r-9") }
        #expect(throws: SessionLinkError.mayNotHire("No hire is waiting under that request.")) {
            try link.completeHire(requestID: "r-9", panelID: UUID(), sessionID: nil, now: now, makeID: counter()) { _, _ in "" }
        }
        #expect(link == before)
    }

    @Test func aTerminalThatHoldsOrHeldAMemberTakesNoHire() throws {
        var link = team()
        _ = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        // One is in the team, the other left it: what it wrote still names that terminal.
        link.members[3].leftAt = now
        for taken in [frontend, tests] {
            #expect(throws: SessionLinkError.mayNotHire("That terminal already holds a member of the team.")) {
                try link.completeHire(requestID: "r-1", panelID: taken, sessionID: nil, now: now, makeID: counter()) { _, _ in "" }
            }
        }
        #expect(link.pendingHires.count == 1 && link.members.count == 4)
    }

    @Test func aRequestThatIsAlreadyAMemberGoesNoFurther() throws {
        var link = team()
        let panel = UUID()
        _ = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        let member = try link.completeHire(requestID: "r-1", panelID: panel, sessionID: nil, now: now, makeID: counter()) { _, _ in "" }
        #expect(member.sessionID == nil)
        // The same request in another terminal is not a second member, and starts nothing.
        #expect(throws: SessionLinkError.alreadyHired("Review")) {
            try link.completeHire(requestID: "r-1", panelID: UUID(), sessionID: nil, now: now, makeID: counter()) { _, _ in "" }
        }
        #expect(throws: SessionLinkError.alreadyHired("Review")) { try link.beginHire(requestID: "r-1") }
        #expect(link.members.count == 5)
        // Once that member left, the request says so: it is not in the team, and it is not hired again.
        _ = try link.dismiss(panel, by: .owner, now: now, makeID: counter())
        #expect(throws: SessionLinkError.alreadyLeft("Review")) {
            try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        }
        #expect(throws: SessionLinkError.alreadyLeft("Review")) {
            try link.completeHire(requestID: "r-1", panelID: UUID(), sessionID: nil, now: now, makeID: counter()) { _, _ in "" }
        }
        #expect(link.pendingHires.isEmpty && link.members.count == 5)
    }

    @Test func aPausedTeamHiresNobodyUntilItRunsAgain() throws {
        var link = team()
        _ = try link.scheduleHire(technicalLead("Before"), by: ceo, requestID: "r-0", installedModels: installed, now: now)
        for reason in [SessionLink.PauseReason.byPerson, .memberClosed] {
            link.pause(reason)
            #expect(link.hireProblem(technicalLead(), by: ceo, installedModels: installed) == .mayNotHire("This team is paused: nothing is hired until your user lets it run again."), "\(reason)")
            #expect(throws: SessionLinkError.self) { try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now) }
            // A member that hires nobody is told that first: the pause changes nothing for it.
            #expect(link.hireProblem(technicalLead(), by: tests, installedModels: installed) == .mayNotHire("Only the CEO hires technical leads. Ask CEO."))
            link.resume()
        }
        #expect(link.pendingHires.map(\.requestID) == ["r-0"])
        // A hire accepted before the pause still joins during it: its introduction waits with the rest.
        link.pause(.byPerson)
        let panel = UUID()
        _ = try link.completeHire(requestID: "r-0", panelID: panel, sessionID: nil, now: now, makeID: counter()) { _, reference in "intro #\(reference)" }
        #expect(link.nextDelivery(to: panel) == nil)
        link.resume()
        #expect(link.nextDelivery(to: panel)?.kind == .introduction)
        #expect(link.hireProblem(technicalLead(), by: ceo, installedModels: installed) == nil)
    }

    @Test func aHireIsFoundByItsRequestBeforeAndAfterItJoins() throws {
        var link = team()
        let pending = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        let failing = try link.scheduleHire(technicalLead("Other"), by: ceo, requestID: "r-2", installedModels: installed, now: now)
        link.failHire(requestID: "r-2", reason: "x")
        #expect(link.pendingHire(requestID: "r-1") == pending)
        #expect(link.pendingHire(requestID: "r-2")?.isFailed == true && link.pendingHire(requestID: "r-2")?.hire == failing.hire)
        #expect(link.hiresBeingStarted == [pending])
        #expect(link.member(hiredUnder: "r-1") == nil)
        let member = try link.completeHire(requestID: "r-1", panelID: UUID(), sessionID: nil, now: now, makeID: counter()) { _, _ in "" }
        #expect(link.pendingHire(requestID: "r-1") == nil)
        #expect(link.member(hiredUnder: "r-1") == member)
        #expect(link.hiresBeingStarted.isEmpty)
        #expect(link.pendingHire(requestID: "nobody") == nil && link.member(hiredUnder: "nobody") == nil)
    }

    @Test func whenTheTeamEndsNothingJoinsThroughAHireBeingStarted() throws {
        var link = team()
        let panel = UUID()
        _ = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        _ = try link.beginHire(requestID: "r-1")
        link.end()
        // It is kept as failed: the app closes what it had opened for it.
        #expect(link.pendingHires.map(\.state) == [.failed(reason: "The team ended before this hire was started.")])
        #expect(throws: SessionLinkError.ended) {
            try link.completeHire(requestID: "r-1", panelID: panel, sessionID: nil, now: now, makeID: counter()) { _, _ in "" }
        }
        #expect(throws: SessionLinkError.ended) { try link.beginHire(requestID: "r-1") }
        #expect(throws: SessionLinkError.ended) {
            try link.scheduleHire(technicalLead("Other"), by: ceo, requestID: "r-2", installedModels: installed, now: now)
        }
        #expect(link.members.count == 4)
    }

    @Test func onlyTheNewestFailuresAreKept() throws {
        var link = team()
        for number in 1...8 {
            _ = try link.scheduleHire(technicalLead("W\(number)"), by: ceo, requestID: "r-\(number)", installedModels: installed, now: now)
        }
        // One stays open; the others fail, the oldest request last.
        for number in [2, 3, 4, 5, 6, 7, 1] { link.failHire(requestID: "r-\(number)", reason: "x") }
        #expect(SessionLink.failedHiresKept == 5)
        // Five failures stay: the one just recorded, and the newest of the others.
        #expect(link.pendingHires.map(\.requestID) == ["r-1", "r-4", "r-5", "r-6", "r-7", "r-8"])
        #expect(link.hiresBeingStarted.map(\.requestID) == ["r-8"])
    }

    @Test func aNameIsTakenWhateverItsCaseOrAccents() throws {
        var link = team()
        _ = try link.scheduleHire(technicalLead("Élise"), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        for name in ["Elise", "ÉLISE", " élise "] {
            #expect(link.hireProblem(technicalLead(name), by: ceo, installedModels: installed) == .duplicateName(name.trimmingCharacters(in: .whitespaces)), "\(name)")
        }
        #expect(link.hireProblem(technicalLead("TESTS"), by: ceo, installedModels: installed) == .duplicateName("TESTS"))
        #expect(link.hireProblem(technicalLead("Elisa"), by: ceo, installedModels: installed) == nil)
    }

    // MARK: A request is used once

    @Test func aRequestStaysUsedWhenANewHireTakesItsFailuresName() throws {
        var link = team()
        _ = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        let recorded = link.failHire(requestID: "r-1", reason: "Its terminal could not be opened.")
        let failed = try #require(recorded)
        // Another hire under the same name, asked with a new request: the failure's row goes.
        let second = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-2", installedModels: installed, now: now.addingTimeInterval(60))
        #expect(link.pendingHires == [second])
        let before = link

        // The first request, sent again late: it starts nothing, and is told how it ended.
        let replayed = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now.addingTimeInterval(120))
        #expect(replayed == failed)
        #expect(replayed.state == .failed(reason: "Its terminal could not be opened."))
        #expect(link == before)
        // Nothing can be started or joined under it either, and the reason is the same.
        #expect(throws: SessionLinkError.mayNotHire("That hire failed: Its terminal could not be opened.")) { try link.beginHire(requestID: "r-1") }
        #expect(throws: SessionLinkError.mayNotHire("That hire failed: Its terminal could not be opened.")) {
            try link.completeHire(requestID: "r-1", panelID: UUID(), sessionID: nil, now: now, makeID: counter()) { _, _ in "" }
        }
        // The same request for another hire is still a mistake.
        #expect(throws: SessionLinkError.mayNotHire("That request was already used for another hire.")) {
            try link.scheduleHire(technicalLead("Other"), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        }
        #expect(link == before)
        // The second hire goes on as if nothing was asked.
        let member = try link.completeHire(requestID: "r-2", panelID: UUID(), sessionID: nil, now: now, makeID: counter()) { _, _ in "" }
        #expect(member.name == "Review" && link.pendingHires.isEmpty)
        let again = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        #expect(again == failed && link.pendingHires.isEmpty && link.currentMembers.count == 5)
    }

    @Test func aRequestStaysUsedWhenThePersonClearsItsFailure() throws {
        var link = team()
        _ = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        let recorded = link.failHire(requestID: "r-1", reason: "No memory left.")
        let failed = try #require(recorded)
        let cleared = link.forgetHire(requestID: "r-1")
        #expect(cleared && link.pendingHires.isEmpty)
        // Nothing of it is shown, and it holds neither a place, a name nor a color.
        #expect(link.pendingHire(requestID: "r-1") == nil && link.hiresBeingStarted.isEmpty)
        #expect(link.hireProblem(technicalLead(), by: ceo, installedModels: installed) == nil)
        #expect(link.nextColorIndex() == 4)
        // Its request is used up all the same: replayed, it is that failure, and no new hire.
        let before = link
        let replayed = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now.addingTimeInterval(300))
        #expect(replayed == failed && link == before)
        // Cleared a second time, or failed again, it changes nothing.
        let clearedAgain = link.forgetHire(requestID: "r-1")
        let failedAgain = link.failHire(requestID: "r-1", reason: "Something else.")
        #expect(!clearedAgain && failedAgain == nil && link == before)
        // The name is free for a request of its own.
        let fresh = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-2", installedModels: installed, now: now)
        #expect(fresh.state == .scheduled && link.pendingHires == [fresh])
    }

    @Test func aFailurePushedOutByNewerOnesKeepsItsRequestUsed() throws {
        var link = team()
        for number in 1...7 {
            _ = try link.scheduleHire(technicalLead("W\(number)"), by: ceo, requestID: "r-\(number)", installedModels: installed, now: now)
            link.failHire(requestID: "r-\(number)", reason: "Failure \(number).")
        }
        // Five failures are shown; the two oldest are not, and their requests are still used.
        #expect(link.pendingHires.map(\.requestID) == ["r-3", "r-4", "r-5", "r-6", "r-7"])
        let before = link
        for number in 1...7 {
            let replayed = try link.scheduleHire(technicalLead("W\(number)"), by: ceo, requestID: "r-\(number)", installedModels: installed, now: now)
            #expect(replayed.state == .failed(reason: "Failure \(number)."), "request \(number)")
        }
        #expect(link == before)
    }

    @Test func usedRequestsAreSavedWithTheTeamAndAnOlderTeamHasNone() throws {
        var link = team()
        _ = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        let recorded = link.failHire(requestID: "r-1", reason: "No memory left.")
        let failed = try #require(recorded)
        link.forgetHire(requestID: "r-1")
        var read = try JSONDecoder().decode(SessionLink.self, from: JSONEncoder().encode(link))
        #expect(read == link)
        let replayed = try read.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        #expect(replayed == failed && read == link)
        // A team saved before this was kept reads with no used request: nothing else changes.
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(team())) as? [String: Any])
        var older = json
        older["putAwayHires"] = nil
        #expect(json["putAwayHires"] != nil && older.count == json.count - 1)
        let decoded = try JSONDecoder().decode(SessionLink.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(decoded.putAwayHires.isEmpty)
    }

    @Test func onlyTheNewestUsedRequestsOfFailuresAreKept() throws {
        var link = team()
        let kept = SessionLink.putAwayHiresKept
        #expect(kept == 200)
        // Many failures of one name, each under its own request: each new try puts the last away.
        for number in 1...(kept + 3) {
            _ = try link.scheduleHire(technicalLead(), by: ceo, requestID: "r-\(number)", installedModels: installed, now: now)
            link.failHire(requestID: "r-\(number)", reason: "x")
        }
        // The last failure is shown; of the others the newest are kept, the oldest two are gone.
        #expect(link.pendingHires.map(\.requestID) == ["r-\(kept + 3)"])
        #expect(link.putAwayHires.count == kept)
        #expect(link.putAwayHires.first?.requestID == "r-3" && link.putAwayHires.last?.requestID == "r-\(kept + 2)")
    }

    // MARK: Levels, lines and colors

    @Test func aHireHasItsColorFromTheMomentItIsWrittenDown() throws {
        var link = team()
        let first = try link.scheduleHire(technicalLead("One"), by: ceo, requestID: "r-1", installedModels: installed, now: now)
        let second = try link.scheduleHire(technicalLead("Two"), by: ceo, requestID: "r-2", installedModels: installed, now: now)
        #expect(first.colorIndex == 4 && second.colorIndex == 5)
        // A failed hire gives its color back.
        link.failHire(requestID: "r-1", reason: "x")
        let third = try link.scheduleHire(technicalLead("Three"), by: ceo, requestID: "r-3", installedModels: installed, now: now)
        #expect(third.colorIndex == 4)
        let member = try link.completeHire(requestID: "r-2", panelID: UUID(), sessionID: nil, now: now, makeID: counter()) { _, _ in "" }
        #expect(member.colorIndex == 5)
    }

    @Test func aHiredTechnicalLeadHiresItsWorkerAndAHiredWorkerHiresNobody() throws {
        var link = team()
        let data = try hire(technicalLead("Data"), by: ceo, requestID: "r-1", in: &link)
        #expect(link.mayHire(data.panelID) == [.worker])
        // Its worker, a place of its own in the agreed team, joins under it.
        _ = try link.scheduleHire(worker(), by: data.panelID, requestID: "r-2", installedModels: installed, now: now)
        let lint = try link.completeHire(requestID: "r-2", panelID: UUID(), sessionID: nil, now: now, makeID: SessionLink.randomReference) { _, reference in "AGENTS cmux #\(reference): hi" }
        #expect(link.mayHire(lint.panelID).isEmpty)
        #expect(lint.supervisor == data.panelID && data.supervisor == ceo)
        // Data reports to the CTO, whoever hired it; its own hire reports to it.
        #expect(link.supervisor(of: data.panelID) == backend && link.supervisor(of: lint.panelID) == data.panelID)
        let events: [SessionLinkEvent] = [.hired(member: data.panelID, by: ceo), .hired(member: lint.panelID, by: data.panelID)]
        #expect(link.log.filter { $0.kind == .event }.compactMap(\.event) == events)
    }

}
