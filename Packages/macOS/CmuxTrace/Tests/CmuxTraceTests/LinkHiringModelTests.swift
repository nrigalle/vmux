import Foundation
import Testing
@testable import CmuxTrace

/// The links model and hiring: what it accepts is on disk before it answers, what it cannot
/// save it refuses, and the limit, the table and the working rules are the ones it was given.
@MainActor
@Suite("Hiring through the model")
struct LinkHiringModelTests {
    private let ceo = UUID()
    private let backend = UUID()
    private let frontend = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private let installed: Set<String> = ["claude-opus-5-5", "gpt-6-astra", "gpt-6.1-sol", "claude-haiku-4-5"]

    private var members: [SessionLinkMember] {
        [
            SessionLinkMember(panelID: ceo, sessionID: nil, provider: .claude, name: "CEO", role: ""),
            SessionLinkMember(panelID: backend, sessionID: nil, provider: .codex, name: "Backend", role: "Owns the API.", rank: .cto),
            SessionLinkMember(panelID: frontend, sessionID: nil, provider: .claude, name: "Frontend", role: ""),
        ]
    }

    /// A technical lead for a part of the plan: what the seats hire.
    private func technicalLead(_ name: String = "Review") -> SessionLinkHire {
        SessionLinkHire(
            name: name, rank: .technicalLead, provider: .codex, model: "gpt-6.1-sol", effort: "high", role: "Reviews the export.", task: "Review the endpoint.")
    }

    private func setWritable(_ isWritable: Bool, _ directory: TestDirectory) throws {
        try FileManager.default.setAttributes([.posixPermissions: isWritable ? 0o755 : 0o555], ofItemAtPath: directory.url.path)
    }

    /// The team as a launch of the app would read it from the file.
    private func onDisk(_ file: URL, _ linkID: UUID) throws -> SessionLink {
        let launched = TraceLinksModel(fileURL: file, now: { [now] in now })
        return try #require(launched.link(linkID))
    }

    private func team(
        in directory: TestDirectory, hiringRule: SessionLinkHiringRule = .standard
    ) throws -> (model: TraceLinksModel, linkID: UUID, file: URL) {
        let file = directory.url.appendingPathComponent("teams.json")
        let model = TraceLinksModel(fileURL: file, hiringRule: hiringRule, now: { [now] in now })
        let linkID = try model.create(workspaceID: UUID(), workspaceName: "Lab", members: members, brief: "Ship the CSV export.", ceo: ceo, cto: backend)
        model.update(linkID) { link in
            link.setCTO(backend)
        }
        #expect(model.storageError == nil)
        return (model, linkID, file)
    }

    // MARK: Written down before anything opens

    @Test func aHireIsOnDiskBeforeItIsAccepted() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        #expect(model.hireProblem(technicalLead(), by: ceo, installedModels: installed) == nil)
        let pending = try model.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed)
        #expect(pending.state == .scheduled && pending.scheduledAt == now && pending.hirer == ceo)
        // A launch right now finds it, still to be started.
        #expect(try onDisk(file, linkID).pendingHires == [pending])
        // The same request again is the same hire, and writes nothing.
        let bytes = try Data(contentsOf: file)
        #expect(try model.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed) == pending)
        #expect(try Data(contentsOf: file) == bytes)
    }

    // MARK: An introduction given on the agent's command line

    @Test func anIntroductionGivenAtLaunchJoinsAsGivenAndIsNeverQueuedForTyping() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        _ = try model.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed)
        #expect(model.beginHire(requestID: "r-1", in: linkID))
        let bytes = try Data(contentsOf: file)
        let given = try model.introductionForLaunch(requestID: "r-1", in: linkID, workspaceName: "Lab")
        // Its text names the hire and carries its reference as its delivery id, in its envelope
        // only (origin contract v3); nothing is written in the team.
        #expect(given.text.hasPrefix("From cmux #\(given.reference): ") && given.text.components(separatedBy: given.reference).count == 2)
        #expect(given.text.contains("Review"))
        #expect(given.text.last?.isNewline == false)
        #expect(try Data(contentsOf: file) == bytes)
        // It joins with that very introduction, as given, and nothing is left to type to it.
        let terminal = UUID()
        _ = try model.completeHire(requestID: "r-1", panelID: terminal, sessionID: nil, in: linkID, workspaceName: "Lab", introducedAtLaunch: given)
        let link = try #require(model.link(linkID))
        let introductions = link.log.filter { $0.kind == .introduction && $0.to == terminal }
        #expect(introductions.count == 1)
        #expect(introductions.first?.id == given.reference && introductions.first?.text == given.text)
        #expect(introductions.first?.state == .queued)
        #expect(link.nextDelivery(to: terminal)?.id == given.reference)
        // And it is on disk, under that reference.
        #expect(try onDisk(file, linkID).log.contains { $0.id == given.reference && $0.text == given.text })
    }

    /// The member and its launch brief are one durable commit; a refused save leaves neither behind.
    @Test func aLaunchedMemberAndItsBriefPersistAtomically() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        _ = try model.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed)
        #expect(model.beginHire(requestID: "r-1", in: linkID))
        let given = try model.introductionForLaunch(requestID: "r-1", in: linkID)
        let terminal = UUID()
        let before = try #require(model.link(linkID))
        let bytes = try Data(contentsOf: file)
        try setWritable(false, directory)
        defer { try? setWritable(true, directory) }
        #expect(throws: SessionLinkError.notSaved) {
            try model.completeHire(requestID: "r-1", panelID: terminal, sessionID: nil, in: linkID, introducedAtLaunch: given)
        }
        #expect(model.link(linkID) == before)
        #expect(try Data(contentsOf: file) == bytes)
        try setWritable(true, directory)
        _ = try model.completeHire(requestID: "r-1", panelID: terminal, sessionID: nil, in: linkID, introducedAtLaunch: given)
        let restored = try onDisk(file, linkID)
        #expect(restored.currentMember(inPanel: terminal) != nil)
        #expect(restored.log.contains { $0.id == given.reference && $0.kind == .introduction })
        #expect(restored.pendingHire(requestID: "r-1") == nil)
    }

    @Test func aHireWithNoIntroductionGivenAtLaunchIsIntroducedByTyping() throws {
        let directory = try TestDirectory()
        let (model, linkID, _) = try team(in: directory)
        _ = try model.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed)
        #expect(model.beginHire(requestID: "r-1", in: linkID))
        let terminal = UUID()
        _ = try model.completeHire(requestID: "r-1", panelID: terminal, sessionID: nil, in: linkID)
        let introduction = try #require(model.link(linkID)?.nextDelivery(to: terminal))
        #expect(introduction.kind == .introduction && introduction.state == .queued)
    }

    @Test func aHireThatCannotBeSavedIsRefusedAndLeavesNothing() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        let before = try #require(model.link(linkID))
        let bytes = try Data(contentsOf: file)
        try setWritable(false, directory)
        defer { try? setWritable(true, directory) }
        #expect(throws: SessionLinkError.notSaved) { try model.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed) }
        #expect(model.link(linkID) == before && model.storageError != nil)
        #expect(try Data(contentsOf: file) == bytes)
        // Once saving works, the same request is accepted.
        try setWritable(true, directory)
        _ = try model.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed)
        #expect(try onDisk(file, linkID).pendingHires.map(\.requestID) == ["r-1"])
    }

    // MARK: The limit, the table and the working rules it was given

    // MARK: Started, then a member

    @Test func aHireThatCannotBeSavedAsAMemberIsNotOne() throws {
        let directory = try TestDirectory()
        let (model, linkID, _) = try team(in: directory)
        _ = try model.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed)
        model.beginHire(requestID: "r-1", in: linkID)
        let before = try #require(model.link(linkID))
        try setWritable(false, directory)
        defer { try? setWritable(true, directory) }
        let panel = UUID()
        #expect(throws: SessionLinkError.notSaved) { try model.completeHire(requestID: "r-1", panelID: panel, sessionID: nil, in: linkID) }
        // No member, nothing to deliver: the hire is still being started.
        #expect(model.link(linkID) == before)
        #expect(model.link(containing: panel) == nil)
        // The app then closes what it opened and records the failure: that is a fact, kept in
        // memory even while nothing can be saved.
        let failed = model.failHire(requestID: "r-1", reason: "It could not be saved.", in: linkID)
        #expect(failed)
        #expect(model.link(linkID)?.pendingHires.map(\.state) == [.failed(reason: "It could not be saved.")])
        #expect(model.storageError != nil)
    }

    @Test func aFailureIsSavedAndAnswersWhetherAHireWasWaiting() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        _ = try model.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed)
        let failed = model.failHire(requestID: "r-1", reason: "Its terminal could not be opened.", in: linkID)
        let unknown = model.failHire(requestID: "r-9", reason: "x", in: linkID)
        let elsewhere = model.failHire(requestID: "r-1", reason: "x", in: UUID())
        let notWaiting = model.beginHire(requestID: "r-1", in: linkID)
        #expect(failed && !unknown && !elsewhere && !notWaiting)
        #expect(try onDisk(file, linkID).pendingHires.map(\.state) == [.failed(reason: "Its terminal could not be opened.")])
        #expect(throws: SessionLinkError.mayNotHire("That hire failed: Its terminal could not be opened.")) {
            try model.completeHire(requestID: "r-1", panelID: UUID(), sessionID: nil, in: linkID)
        }
        #expect(throws: SessionLinkError.notLinked) { try model.completeHire(requestID: "r-1", panelID: UUID(), sessionID: nil, in: UUID()) }
        // The person puts the failure away.
        let forgotten = model.forgetHire(requestID: "r-1", in: linkID)
        #expect(forgotten)
        #expect(try onDisk(file, linkID).pendingHires.isEmpty)
    }

    @Test func aTerminalOfAnotherTeamTakesNoHire() throws {
        let directory = try TestDirectory()
        let (model, linkID, _) = try team(in: directory)
        let elsewhere = UUID()
        _ = try model.create(workspaceID: UUID(), workspaceName: "Other", members: [
            SessionLinkMember(panelID: elsewhere, sessionID: nil, provider: .claude, name: "A", role: ""),
            SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: "B", role: ""),
        ], brief: "")
        _ = try model.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed)
        #expect(throws: SessionLinkError.mayNotHire("That terminal already holds a member of the team.")) {
            try model.completeHire(requestID: "r-1", panelID: elsewhere, sessionID: nil, in: linkID)
        }
        #expect(model.link(containing: elsewhere)?.id != linkID)
    }

    @Test func whatWasBeingStartedIsStillThereAfterARelaunch() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        _ = try model.scheduleHire(technicalLead("One"), by: ceo, requestID: "r-1", installedModels: installed)
        _ = try model.scheduleHire(technicalLead("Two"), by: ceo, requestID: "r-2", installedModels: installed)
        _ = try model.scheduleHire(technicalLead("Three"), by: ceo, requestID: "r-3", installedModels: installed)
        model.beginHire(requestID: "r-2", in: linkID)
        model.failHire(requestID: "r-3", reason: "No terminal.", in: linkID)
        // A launch settles nothing by itself: what to do with a hire left half way is the
        // app's to decide, from what it opened.
        let relaunched = try onDisk(file, linkID)
        #expect(relaunched.pendingHires == model.link(linkID)?.pendingHires)
        #expect(relaunched.pendingHires.map(\.state) == [.scheduled, .starting, .failed(reason: "No terminal.")])
        #expect(relaunched.pendingHires.map(\.colorIndex) == [3, 4, 5])
    }

    // MARK: Leaving, levels, and what hires start with

    @Test func aTeamIsStartedWithTheCeilingThePersonChose() throws {
        let directory = try TestDirectory()
        let file = directory.url.appendingPathComponent("teams.json")
        let model = TraceLinksModel(fileURL: file)
        let linkID = try model.create(workspaceID: UUID(), workspaceName: "Lab", members: members, brief: "", hirePermissions: .askFirst)
        #expect(try onDisk(file, linkID).hirePermissions == .askFirst)
        // Each member has its place as its color from the start.
        #expect(model.link(linkID)?.members.map(\.colorIndex) == [0, 1, 2])
    }

    // MARK: The CEO chosen with the team

    @Test func anIntroductionThatStillWaitsIsTypedAsItWasWrittenAfterARelaunch() throws {
        let directory = try TestDirectory()
        let file = directory.url.appendingPathComponent("teams.json")
        let model = TraceLinksModel(fileURL: file, now: { [now] in now })
        let linkID = try model.create(workspaceID: UUID(), workspaceName: "Lab", members: members, brief: "Ship the CSV export.", ceo: ceo)
        let written = try #require(model.link(linkID)?.log.filter { $0.kind == .introduction }.map(\.text))
        // The app is closed before anything was typed. The next launch does not know the
        // workspace's name: what waits was written with today's rules and stays word for word.
        let bytes = try Data(contentsOf: file)
        let relaunched = TraceLinksModel(fileURL: file, now: { [now] in now.addingTimeInterval(60) })
        #expect(relaunched.link(linkID)?.log.filter { $0.kind == .introduction }.map(\.text) == written)
        #expect(relaunched.link(linkID) == model.link(linkID))
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test func aCEOThatIsNoneOfTheMembersStartsNoTeam() throws {
        let directory = try TestDirectory()
        let file = directory.url.appendingPathComponent("teams.json")
        let model = TraceLinksModel(fileURL: file, now: { [now] in now })
        #expect(throws: SessionLinkError.unknownMember(name: "", members: ["CEO", "Backend", "Frontend"])) {
            try model.create(workspaceID: UUID(), workspaceName: "Lab", members: members, brief: "", ceo: UUID())
        }
        #expect(model.links.isEmpty && !FileManager.default.fileExists(atPath: file.path))
        // Without a CEO a team starts as before: nobody in the seat, nothing said of one.
        let linkID = try model.create(workspaceID: UUID(), workspaceName: "Lab", members: members, brief: "")
        let link = try #require(model.link(linkID))
        #expect(link.ceo == nil && !link.log.contains { $0.text.contains("CEO of this team") || $0.text.contains("the team's CEO") })
    }

    // MARK: Leads chosen with the team

    // MARK: Reports

    // MARK: Teams of before

    @Test func aDismissalIsSavedBeforeItAnswersAndRefusedWhenItCannotBe() throws {
        let directory = try TestDirectory()
        let (model, linkID, file) = try team(in: directory)
        // A hire of the lead, with a message waiting for it.
        let review = UUID()
        _ = try model.scheduleHire(technicalLead(), by: ceo, requestID: "r-1", installedModels: installed)
        _ = try model.completeHire(requestID: "r-1", panelID: review, sessionID: nil, in: linkID)
        _ = try model.send(from: backend, to: "Review", text: "Start with the endpoint.")
        try setWritable(false, directory)
        #expect(throws: SessionLinkError.notSaved) { try model.dismiss(review, by: .owner, in: linkID) }
        #expect(model.link(containing: review)?.id == linkID)
        #expect(model.waits[review] == nil)
        try setWritable(true, directory)

        let left = try model.dismiss(review, by: .owner, in: linkID)
        #expect(left.name == "Review" && left.leftAt == now && left.isHire)
        let saved = try onDisk(file, linkID)
        #expect(saved.currentMembers.map(\.name) == ["CEO", "Backend", "Frontend"])
        #expect(saved.member(inPanel: review)?.leftAt == now)
        #expect(saved.log.filter { $0.to == review }.allSatisfy { $0.state == .cancelled(reason: "Not sent · Review left") })
        #expect(saved.log.filter { $0.to == review }.map(\.kind) == [.introduction, .message])
        #expect(saved.events.compactMap(\.event) == [.hired(member: review, by: ceo), .dismissed(member: review, by: nil)])
        // Its terminal is in no team any more, and what it asks is refused by name.
        #expect(model.link(containing: review) == nil)
        #expect(model.waits[review] == nil)
        #expect(throws: SessionLinkError.alreadyLeft("Review")) { try model.send(from: review, to: "CEO", text: "hello") }
        #expect(throws: SessionLinkError.notLinked) { try model.dismiss(backend, by: .owner, in: UUID()) }

        // A session the person linked is not an agent's to remove, and a refusal writes nothing.
        let bytes = try Data(contentsOf: file)
        #expect(throws: SessionLinkError.removedByOwnerOnly) { try model.dismiss(frontend, by: .member(ceo), in: linkID) }
        #expect(throws: SessionLinkError.removedByOwnerOnly) { try model.dismiss(ceo, by: .member(backend), in: linkID) }
        #expect(try Data(contentsOf: file) == bytes)
        // The person removes it from the Details page.
        _ = try model.dismiss(frontend, by: .owner, in: linkID)
        #expect(try onDisk(file, linkID).currentMembers.map(\.name) == ["CEO", "Backend"])
    }

}
