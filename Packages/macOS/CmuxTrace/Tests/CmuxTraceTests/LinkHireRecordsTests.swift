import Foundation
import Testing
@testable import CmuxTrace

/// Item 60: each hire records its place without declaring a team first.
@Suite("Hire records")
struct LinkHireRecordsTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private let installed: Set<String> = ["gpt-6.1-sol"]

    /// Creates the two seats without staffing.
    private func team(withCTO: Bool = true) -> SessionLink {
        var link = SessionLink(workspaceID: UUID(), members: [
            SessionLinkMember(panelID: ceo, sessionID: nil, provider: .codex, name: "CEO", role: ""),
            SessionLinkMember(panelID: cto, sessionID: nil, provider: .codex, name: "CTO", role: "")
        ], brief: "Export the data.", createdAt: now)
        link.setCEO(ceo)
        if withCTO { link.setCTO(cto) }
        link.log = []
        return link
    }

    /// A hire independent of any declared role or provider.
    private func wanted(_ name: String, rank: SessionLinkRole = .technicalLead) -> SessionLinkHire {
        SessionLinkHire(name: name, rank: rank, provider: .codex, model: "gpt-6.1-sol", effort: "high", role: name)
    }

    /// Runs the normal scheduled hire lifecycle.
    private func hire(_ name: String, rank: SessionLinkRole = .technicalLead, by hirer: UUID, in link: inout SessionLink) throws -> UUID {
        try link.scheduleHire(wanted(name, rank: rank), by: hirer, requestID: name, installedModels: installed, now: now)
        try link.beginHire(requestID: name, now: now)
        let panel = UUID()
        try link.completeHire(requestID: name, panelID: panel, sessionID: SessionID(storageKey: name), now: now, makeID: SessionLink.randomReference) { _, _ in "Hello." }
        return panel
    }

    /// Independent workers may start together without an arbitrary two-worker ceiling.
    @Test func aThirdWorkerIsAcceptedIncludingPendingHires() throws {
        var link = team()
        let lead = try hire("Export", by: ceo, in: &link)
        _ = try hire("Parser", rank: .worker, by: lead, in: &link)
        try link.scheduleHire(wanted("Tests", rank: .worker), by: lead, requestID: "Tests", installedModels: installed, now: now)
        try link.scheduleHire(wanted("Third", rank: .worker), by: lead, requestID: "Third", installedModels: installed, now: now)
        #expect(link.hiresBeingStarted.map(\.hire.name) == ["Tests", "Third"])
    }

    /// A missing CTO still refuses the first lead without accepting a hire.
    @Test func aLeadStillNeedsACTOAndRefusalRecordsNothing() {
        var link = team(withCTO: false)
        let before = link
        #expect(throws: SessionLinkError.self) { try link.scheduleHire(wanted("Export"), by: ceo, requestID: "Export", installedModels: installed, now: now) }
        #expect(link == before)
    }

    /// Resuming a saved worker does not fail merely because two teammates already run.
    @Test func parkedWorkersReturnWithoutAnArbitraryCapacityLimit() throws {
        var link = team()
        let lead = try hire("Export", by: ceo, in: &link)
        let old = try hire("Parser", rank: .worker, by: lead, in: &link)
        _ = try hire("Tests", rank: .worker, by: lead, in: &link)
        try link.letGo(old, by: .member(lead), why: nil, now: now)
        _ = link.confirmLetGo(old, now: now)
        _ = try hire("New", rank: .worker, by: lead, in: &link)
        try link.bringBack(old, by: .member(lead), now: now)
        let returned = link.confirmBroughtBack(old, now: now)
        #expect(returned)
        #expect(link.actingRank(of: old) == .worker)
    }

    /// "From your user #<id>:" marks the person's messages and "From cmux #<id>:" the app's: no
    /// hire may take either name, whatever its case, and a refusal records nothing.
    @Test func aHireCannotTakeThePersonsOrTheAppsName() {
        var link = team()
        for name in ["your user", "Your  User", "CMUX"] {
            let before = link
            #expect(throws: SessionLinkError.invalidName(name)) {
                try link.scheduleHire(wanted(name), by: ceo, requestID: name, installedModels: installed, now: now)
            }
            #expect(link == before)
        }
    }

    /// A legacy unqualified completion cannot retire two independent branches.
    @Test func endingWithoutABranchRefusesAmbiguousParallelWork() throws {
        var link = team()
        _ = try hire("Export", by: ceo, in: &link)
        _ = try hire("Import", by: ceo, in: &link)
        let before = link
        #expect(throws: SessionLinkError.self) { try link.endStep(by: ceo, now: now) }
        #expect(link == before)
    }

    /// A stop request is still in progress until the host verifies exit and closes its tab.
    @Test func letGoDoesNotClaimCompletionBeforeHostConfirmation() throws {
        var link = team()
        let lead = try hire("Export", by: ceo, in: &link)
        try link.letGo(lead, by: .member(ceo), why: "Done", now: now)
        #expect(link.parkingWords(of: lead) == "being let go")
        #expect(link.runningMembers.contains { $0.panelID == lead })
        let restored = try JSONDecoder().decode(SessionLink.self, from: JSONEncoder().encode(link))
        #expect(restored.currentMember(inPanel: lead)?.parking?.failedDuring == .lettingGo)
        #expect(restored.status(of: lead) == .failed)
        let confirmed = link.confirmLetGo(lead, now: now)
        #expect(confirmed)
        #expect(link.status(of: lead) == .parked)
    }

    /// Completion follows supervisor ancestry and preserves sibling work and launches.
    @Test func endingOneBranchLeavesItsSiblingIntact() throws {
        var link = team()
        let left = try hire("Export", by: ceo, in: &link)
        let right = try hire("Import", by: ceo, in: &link)
        let worker = try hire("Parser", rank: .worker, by: left, in: &link)
        let sibling = try hire("Reader", rank: .worker, by: right, in: &link)
        let nested = UUID()
        link.members.append(SessionLinkMember(panelID: nested, sessionID: SessionID(storageKey: "nested"), provider: .codex,
                                              name: "Nested", role: "Older saved descendant", supervisor: worker, rank: .worker, hiredAt: now))
        try link.scheduleHire(wanted("Queued", rank: .worker), by: left, requestID: "Queued", installedModels: installed, now: now)
        try link.scheduleHire(wanted("Starting", rank: .worker), by: left, requestID: "Starting", installedModels: installed, now: now)
        try link.beginHire(requestID: "Starting", now: now)
        try link.scheduleHire(wanted("Other queued", rank: .worker), by: right, requestID: "Other", installedModels: installed, now: now)
        let siblingBefore = [right, sibling].compactMap { link.currentMember(inPanel: $0) }
        let otherPending = link.pendingHire(requestID: "Other")

        let retiring = try link.endStep(branch: left, by: cto, now: now)

        #expect(Set(retiring) == [left, worker, nested])
        #expect(retiring.allSatisfy { link.status(of: $0) == .retiring })
        #expect([right, sibling].compactMap { link.currentMember(inPanel: $0) } == siblingBefore)
        #expect(link.pendingHire(requestID: "Other") == otherPending)
        #expect(link.isActive && link.members.prefix(2).allSatisfy { $0.parking == nil })
        #expect(link.pendingHire(requestID: "Queued")?.isFailed == true)
        #expect(link.pendingHire(requestID: "Starting")?.isFailed == true)
        #expect(throws: SessionLinkError.self) { try link.beginHire(requestID: "Queued", now: now) }
        #expect(throws: SessionLinkError.self) {
            try link.completeHire(requestID: "Starting", panelID: UUID(), sessionID: nil, now: now, makeID: SessionLink.randomReference) { _, _ in "Unexpected" }
        }
        try link.beginHire(requestID: "Other", now: now)
        _ = try link.send(from: right, to: "Reader", text: "Continue the independent branch.", now: now, makeID: SessionLink.randomReference)
    }

    /// An explicit branch can retry a failed descendant after its lead already retired.
    @Test func branchRetryKeepsFailedCleanupWithoutReopeningRetiredMembers() throws {
        var link = team()
        let lead = try hire("Export", by: ceo, in: &link)
        let worker = try hire("Parser", rank: .worker, by: lead, in: &link)
        _ = try link.endStep(branch: lead, by: ceo, now: now)
        link.confirmLetGo(lead, now: now)
        link.parkingFailed(worker, during: .lettingGo, reason: "Close refused", now: now)

        let retry = try link.endStep(branch: lead, by: cto, now: now)

        #expect(retry == [worker])
        #expect(link.status(of: lead) == .parked)
        #expect(link.status(of: worker) == .retiring)
        link.confirmLetGo(worker, now: now)
        let once = link
        let repeated = try link.endStep(branch: lead, by: ceo, now: now)
        #expect(repeated.isEmpty && link == once)
    }

    /// A single branch keeps the legacy command useful without weakening authorization.
    @Test func unambiguousCompletionAndStaffingRightsRemainExplicit() throws {
        var link = team()
        let lead = try hire("Export", by: ceo, in: &link)
        let worker = try hire("Parser", rank: .worker, by: lead, in: &link)
        let before = link
        for actor in [lead, worker, UUID()] {
            #expect(throws: SessionLinkError.self) { try link.endStep(branch: lead, by: actor, now: now) }
        }
        for wrong in [ceo, cto, worker, UUID()] {
            #expect(throws: SessionLinkError.self) { try link.endStep(branch: wrong, by: ceo, now: now) }
        }
        #expect(link == before)
        let retired = try link.endStep(by: ceo, now: now)
        #expect(Set(retired) == [lead, worker])
        #expect(link.isActive)
        #expect(throws: SessionLinkError.self) { try link.scheduleHire(wanted("Extra", rank: .worker), by: lead, requestID: "Extra", installedModels: installed, now: now) }
        link.confirmLetGo(worker, now: now)
        #expect(throws: SessionLinkError.self) { try link.bringBack(worker, by: .member(ceo), now: now) }
    }

    /// Malformed historic supervisor cycles terminate and never drag either seat into cleanup.
    @Test func branchTraversalStopsAtSeatsAndVisitedMembers() throws {
        var link = team()
        let lead = try hire("Export", by: ceo, in: &link)
        let worker = try hire("Parser", rank: .worker, by: lead, in: &link)
        link.members[0].supervisor = worker
        link.members[2].supervisor = worker
        let retiring = try link.endStep(branch: lead, by: cto, now: now)
        #expect(Set(retiring) == [lead, worker])
        #expect(link.members.prefix(2).allSatisfy { $0.parking == nil })
    }

    /// The persisted bridge retains the exact branch and exposes interrupted cleanup on reload.
    @MainActor @Test func modelPersistsBranchScopeBeforeCleanup() throws {
        var link = team()
        let lead = try hire("Export", by: ceo, in: &link)
        let sibling = try hire("Import", by: ceo, in: &link)
        let directory = try TestDirectory()
        let file = directory.url.appendingPathComponent("teams.json")
        let model = TraceLinksModel(fileURL: file, now: { now })
        let id = try model.create(workspaceID: link.workspaceID, workspaceName: "Lab", members: link.members, brief: link.brief, ceo: ceo, cto: cto)
        let bytes = try Data(contentsOf: file)
        #expect(throws: SessionLinkError.self) { try model.endStep(by: ceo) }
        #expect(try Data(contentsOf: file) == bytes)

        let retiring = try model.endStep(branch: lead, by: ceo)

        #expect(retiring == [lead])
        #expect(model.link(id)?.status(of: lead) == .retiring)
        let restored = TraceLinksModel(fileURL: file, now: { now })
        #expect(restored.link(id)?.status(of: lead) == .failed)
        #expect(restored.link(id)?.currentMember(inPanel: lead)?.parking?.failedDuring == .lettingGo)
        #expect(restored.link(id)?.status(of: sibling) == .onTeam)
        #expect(restored.link(id)?.isActive == true)
    }
}
