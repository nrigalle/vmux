import Foundation
import Testing
@testable import CmuxTrace

/// Wave N, the live lab's model defects: no removed verb in any text (N1), a let go member read
/// as let go (N2), the team folder outside the project (N3), the brief as the person's message (N4).
@Suite("Wave N model")
struct LinkWaveNTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private let installed: Set<String> = ["gpt-6.1-sol"]

    /// Message ids "m1", "m2"... in order.
    private func counter() -> () -> String {
        var next = 0
        return { next += 1; return "m\(next)" }
    }

    /// Schedules a hire by `hirer` into the agreed team, on `provider`, returning its request id.
    private func schedule(_ name: String, rank: SessionLinkRole, provider: SessionProvider = .codex, by hirer: UUID, in link: inout SessionLink) throws -> String {
        let model = provider == .codex ? "gpt-6.1-sol" : "claude-opus-5-5"
        let wanted = SessionLinkHire(
            name: name, rank: rank, provider: provider, model: model, effort: "high", role: rank == .worker ? "Tests" : "Export"
        )
        let request = "r-\(name)"
        _ = try link.scheduleHire(wanted, by: hirer, requestID: request, installedModels: ["gpt-6.1-sol", "claude-opus-5-5"], now: now)
        return request
    }

    /// Hires a member by `hirer` into the agreed team, returning its panel.
    private func hire(_ name: String, rank: SessionLinkRole, provider: SessionProvider = .codex, by hirer: UUID, in link: inout SessionLink) throws -> UUID {
        let request = try schedule(name, rank: rank, provider: provider, by: hirer, in: &link)
        _ = try link.beginHire(requestID: request, now: now)
        let panel = UUID()
        _ = try link.completeHire(requestID: request, panelID: panel, sessionID: SessionID(storageKey: "s-\(name)"), now: now, makeID: counter()) { _, _ in "" }
        return panel
    }

    private func team() -> SessionLink {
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
        link.log = []
        return link
    }

    // MARK: N2, a let go member

    @Test func aLetGoMemberReadsAsItsParkingAndActsWithNoLevel() throws {
        var link = team()
        let lead = try hire("Lead", rank: .technicalLead, by: ceo, in: &link)
        #expect(link.actingRank(of: lead) == .technicalLead && link.parkingWords(of: lead) == nil && !link.mayHire(lead).isEmpty)
        try link.letGo(lead, by: .member(cto), why: nil, now: now)
        // From the moment it is asked to go, it holds no level for tools or permissions.
        #expect(link.actingRank(of: lead) == nil && link.mayHire(lead).isEmpty && link.parkingWords(of: lead) == "being let go")
        _ = link.confirmLetGo(lead, now: now)
        #expect(link.parkingWords(of: lead) == "let go" && link.actingRank(of: lead) == nil)
        try link.bringBack(lead, by: .member(cto), now: now)
        #expect(link.parkingWords(of: lead) == "let go" && link.actingRank(of: lead) == nil)
        _ = link.parkingFailed(lead, during: .bringingBack, reason: "No session.", now: now)
        #expect(link.parkingWords(of: lead) == "bring back failed: No session.")
        // The seats always act with their seat.
        #expect(link.actingRank(of: cto) == .cto && link.parkingWords(of: cto) == nil && link.mayHire(cto).isEmpty)
    }

    // MARK: N3, the team folder

    /// The two seats, for a model-level start.
    private var seats: [SessionLinkMember] {
        [
            SessionLinkMember(panelID: ceo, sessionID: nil, provider: .codex, name: "CEO", role: ""),
            SessionLinkMember(panelID: cto, sessionID: nil, provider: .claude, name: "CTO", role: "")
        ]
    }

    @Test @MainActor func theTeamFolderIsTheAppsOwnPerTeamAndEveryIntroductionNamesIt() throws {
        let directory = try TestDirectory()
        let model = TraceLinksModel(fileURL: directory.url.appendingPathComponent("teams.json"), now: { [now] in now })
        // Written before the team exists, for the seats' command lines: they name the same folder.
        let given = model.introductionsForLaunch(workspaceName: "Lab", members: seats, brief: "Ship the CSV export.", ceo: ceo, cto: cto)
        let linkID = try model.create(
            workspaceID: UUID(), workspaceName: "Lab", members: seats, brief: "Ship the CSV export.", ceo: ceo, cto: cto, introducedAtLaunch: given
        )
        let folder = try #require(model.teamFolder(of: linkID))
        #expect(folder.standardizedFileURL.path == directory.url.appendingPathComponent("team-folders/\(linkID.uuidString)").standardizedFileURL.path)
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        for text in given.values.map(\.text) {
            #expect(text.contains("Team folder: \(folder.path)"))
        }
    }

    @Test func aHireIsToldTheTeamFolderToo() throws {
        var link = team()
        let lead = try hire("Lead", rank: .technicalLead, by: ceo, in: &link)
        let prompt = SessionLinkPrompt(workspaceName: "Lab", teamFoldersRoot: "/folders")
        let text = prompt.introduction(for: try #require(link.member(inPanel: lead)), in: link, reference: "m1", task: "Build it.")
        #expect(text.contains("Team folder: /folders/\(link.id.uuidString)"))
        // Without a known folder nothing names a path.
        #expect(!SessionLinkPrompt(workspaceName: "Lab").introduction(for: try #require(link.member(inPanel: lead)), in: link, reference: "m1").contains("Team folder:"))
    }

    // MARK: N4, the brief is the person's message

    @Test @MainActor func theBriefReachesTheCEOAsThePersonsFirstMessage() throws {
        let directory = try TestDirectory()
        let model = TraceLinksModel(fileURL: directory.url.appendingPathComponent("teams.json"), now: { [now] in now })
        let given = model.introductionsForLaunch(workspaceName: "Lab", members: seats, brief: "Ship the CSV export.", ceo: ceo, cto: cto)
        let linkID = try model.create(
            workspaceID: UUID(), workspaceName: "Lab", members: seats, brief: "Ship the CSV export.", ceo: ceo, cto: cto, introducedAtLaunch: given
        )
        var link = try #require(model.link(linkID))
        let brief = try #require(link.log.first { $0.kind == .ownerMessage })
        #expect(brief.to == ceo && brief.text == "Ship the CSV export." && brief.isPending && brief.isFromOwner)
        #expect(link.log.filter { $0.kind == .ownerMessage }.count == 1)
        // The adapter's introduction precedes the person's own first input.
        #expect(link.nextDelivery(to: ceo)?.id == given[ceo]?.reference)
        link.markSent(given[ceo]!.reference, at: now)
        #expect(link.nextDelivery(to: ceo)?.id == brief.id)
        let ceoText = try #require(given[ceo]?.text)
        #expect(!ceoText.contains("Ship the CSV export."))
        // The CTO is not given it: its first brief comes from the CEO.
        #expect(given[cto]?.text.contains("Ship the CSV export.") == false)
    }

    /// At team start the person's assignment goes to the CEO only, whatever its length, and a
    /// hire without a task of its own is not given the person's assignment either.
    @Test @MainActor func atTeamStartTheAssignmentGoesToTheCEOOnly() throws {
        let short = "Ship the CSV export."
        let long = String(repeating: "Ship the CSV export. ", count: SessionLink.maxMessageLength / 20 + 1)
        for assignment in [short, long] {
            let directory = try TestDirectory()
            let model = TraceLinksModel(fileURL: directory.url.appendingPathComponent("teams.json"), now: { [now] in now })
            let given = model.introductionsForLaunch(workspaceName: "Lab", members: seats, brief: assignment, ceo: ceo, cto: cto)
            let linkID = try model.create(
                workspaceID: UUID(), workspaceName: "Lab", members: seats, brief: assignment, ceo: ceo, cto: cto, introducedAtLaunch: given
            )
            var link = try #require(model.link(linkID))
            // Initial assignments keep human origin regardless of the ordinary-message limit.
            let owner = link.log.first { $0.to == ceo && $0.kind == .ownerMessage }
            #expect(owner?.text == assignment.trimmingCharacters(in: .whitespacesAndNewlines))
            #expect(given[ceo]?.text.contains("Ship the CSV export.") == false)
            // The CTO waits for its rules, never the owner's assignment.
            #expect(given[cto]?.text.contains("Ship the CSV export.") == false)
            #expect(link.log.filter { $0.to == cto }.allSatisfy { !$0.text.contains("Ship the CSV export.") })
            #expect(link.nextDelivery(to: cto)?.kind == .introduction)
            // A lead hired without a task of its own is not given it either.
            let lead = try hire("Lead", rank: .technicalLead, by: ceo, in: &link)
            let text = SessionLinkPrompt(workspaceName: "Lab").introduction(for: try #require(link.member(inPanel: lead)), in: link, reference: "m1")
            #expect(!text.contains("Ship the CSV export.") && !text.contains("Assignment:\n"))
        }
    }

    @Test func aLeadOnItsWayOutHasNoAuthorityOverItsWorkers() throws {
        var link = team()
        let lead = try hire("Lead", rank: .technicalLead, by: ceo, in: &link)
        let worker = try hire("Worker", rank: .worker, by: lead, in: &link)
        try link.letGo(worker, by: .member(lead), why: nil, now: now)
        _ = link.confirmLetGo(worker, now: now)
        try link.letGo(lead, by: .member(cto), why: nil, now: now)
        // Letting go, the lead brings back and lets go nobody; the seats still do.
        #expect(throws: SessionLinkError.refused(SessionLink.letGoRefusal(of: "Worker"))) { try link.bringBack(worker, by: .member(lead), now: now) }
        #expect(throws: SessionLinkError.refused(SessionLink.letGoRefusal(of: "Worker"))) {
            try link.letGo(worker, by: .member(lead), why: nil, now: now)
        }
        try link.bringBack(lead, by: .member(cto), now: now)
        _ = link.confirmBroughtBack(lead, now: now)
        try link.bringBack(worker, by: .member(cto), now: now)
    }

    @Test @MainActor func aTeamFolderThatCannotBeMadeRefusesTheStartWithWhy() throws {
        let directory = try TestDirectory()
        let blocked = directory.url.appendingPathComponent("blocked")
        try Data("not a folder".utf8).write(to: blocked)
        let model = TraceLinksModel(fileURL: directory.url.appendingPathComponent("teams.json"), now: { [now] in now }, teamFoldersRoot: blocked)
        do {
            _ = try model.create(workspaceID: UUID(), workspaceName: "Lab", members: seats, brief: "Ship.", ceo: ceo, cto: cto)
            Issue.record("a team started without its folder")
        } catch {
            guard case let .refused(reason) = error else { Issue.record("not a refusal: \(error)"); return }
            #expect(reason.hasPrefix(SessionLink.teamFolderReasonStart) && reason.contains(blocked.path))
        }
        // Nothing was started or saved; a later try runs the same check.
        #expect(model.links.isEmpty && !FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("teams.json").path))
        #expect(throws: SessionLinkError.self) { try model.prepareTeamFolder(of: UUID()) }
    }

    // MARK: Turn 74 review

    // MARK: Item 50, silence during a step

    // MARK: Draft cards (hub request)

    // MARK: N1, removed verbs

    /// The team verbs the CLI runs, read from its dispatch in `CLI/cmux.swift`, found by walking
    /// up from this file: the real list, not a copy of it.
    private static func cliVerbs() throws -> Set<String> {
        var folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while folder.path != "/" {
            let candidate = folder.appendingPathComponent("CLI/cmux.swift")
            if FileManager.default.fileExists(atPath: candidate.path) {
                let source = try String(contentsOf: candidate, encoding: .utf8)
                let pattern = try NSRegularExpression(pattern: #"case "([a-z-]+)":\s*\n\s*try runTrace"#)
                let range = NSRange(source.startIndex..., in: source)
                return Set(pattern.matches(in: source, range: range).compactMap { Range($0.range(at: 1), in: source).map { String(source[$0]) } })
            }
            folder = folder.deletingLastPathComponent()
        }
        throw CocoaError(.fileNoSuchFile)
    }

    /// Every `cmux <word>` a text names that is no verb of the CLI.
    private static func unknownVerbs(in text: String, verbs: Set<String>) -> Set<String> {
        let pattern = try! NSRegularExpression(pattern: #"cmux ([a-z][a-z-]*)"#)
        let range = NSRange(text.startIndex..., in: text)
        let named = pattern.matches(in: text, range: range).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        return Set(named).subtracting(verbs)
    }

}
