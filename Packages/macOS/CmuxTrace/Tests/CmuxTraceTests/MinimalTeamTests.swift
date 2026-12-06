import Foundation
import Testing
@testable import CmuxTrace

@MainActor
@Suite("Four roles and hook skills")
struct MinimalTeamTests {
    /// The user can queue a direct note or a conversation message to its current members.
    @Test func theOwnerCanWriteToAnyCurrentMembers() throws {
        var link = team()
        let lead = link.members[2].panelID
        let direct = try link.sendFromOwner(to: [lead], text: "Check this.", now: Date(), makeID: SessionLink.randomReference)
        #expect(direct.map(\.to) == [lead])
        #expect(direct.allSatisfy { $0.state == .queued && $0.audience == [lead] })
        let members = [link.members[3].panelID, link.members[4].panelID]
        let conversation = try link.sendFromOwner(to: members + [UUID(), members[0]], text: "Both of you.", now: Date(), makeID: SessionLink.randomReference)
        #expect(conversation.map(\.to) == members)
        #expect(conversation.allSatisfy { $0.state == .queued && $0.audience == members })
        #expect(Set(conversation.map(\.postID)).count == 1)
        #expect(link.log == direct + conversation)
    }

    /// Parked members and failed stops cannot send through the shared message path.
    @Test(arguments: [SessionLinkParking.Phase.lettingGo, .parked, .failed])
    func letGoSendersCannotWrite(_ phase: SessionLinkParking.Phase) throws {
        var link = team()
        let sender = link.members[4]
        link.members[4].parking = SessionLinkParking(phase: phase, by: nil, why: nil, sessionID: sender.sessionID, at: Date(), failedDuring: phase == .failed ? .lettingGo : nil)
        let before = link.log
        #expect(throws: SessionLinkError.alreadyLeft(sender.name)) {
            try link.send(from: sender.panelID, to: link.members[2].name, text: "Still here.", now: Date(), makeID: SessionLink.randomReference)
        }
        #expect(link.log == before)
    }

    /// Builds both seats, two technical leads and each lead's own worker.
    private func team() -> SessionLink {
        let roles: [SessionLinkRole] = [.ceo, .cto, .technicalLead, .technicalLead, .worker, .worker]
        var members = roles.enumerated().map { index, role in
            SessionLinkMember(panelID: UUID(), sessionID: SessionID(storageKey: "s\(index)"), provider: .claude,
                              name: "Member \(index)", role: "Assignment \(index)", rank: role, hiredAt: index > 1 ? .distantPast : nil)
        }
        members[4].supervisor = members[2].panelID
        members[5].supervisor = members[3].panelID
        var link = SessionLink(workspaceID: UUID(), members: members, brief: "Ship the export.", createdAt: .distantPast)
        link.setCEO(members[0].panelID)
        link.setCTO(members[1].panelID)
        return link
    }

    /// Checks every pair, the user route and both worker ownership boundaries.
    @Test func onlyTheFixedLinesAcceptMessages() throws {
        var link = team()
        let allowed = Set(["0:1", "1:0", "1:2", "2:1", "1:3", "3:1", "2:4", "4:2", "3:5", "5:3"])
        for from in link.members.indices {
            for to in link.members.indices {
                #expect(link.mayWrite(from: link.members[from].panelID, to: link.members[to].panelID) == allowed.contains("\(from):\(to)"))
            }
        }
        for member in link.members.dropFirst() {
            #expect(throws: SessionLinkError.self) { try link.send(from: member.panelID, to: "user", text: "Hello", now: Date(), makeID: SessionLink.randomReference) }
        }
    }

    /// Fixed hiring authority survives flexible staffing and branch-specific completion.
    @Test func onlyCEOAndTechnicalLeadsHire() throws {
        var link = team()
        let lead = SessionLinkHire(name: "New lead", rank: .technicalLead, provider: .codex, model: "gpt-6.1-sol", effort: "high", role: "")
        let worker = SessionLinkHire(name: "New worker", rank: .worker, provider: .codex, model: "gpt-6.1-sol", effort: "high", role: "")
        #expect(link.mayHire(link.members[0].panelID) == [.technicalLead])
        #expect(link.mayHire(link.members[1].panelID).isEmpty)
        #expect(link.mayHire(link.members[2].panelID) == [.worker])
        #expect(link.mayHire(link.members[4].panelID).isEmpty)
        #expect(link.hireProblem(lead, by: link.ceo!, installedModels: [lead.model]) == nil)
        #expect(link.hireProblem(lead, by: link.cto!, installedModels: [lead.model]) != nil)
        var withoutCTO = link
        withoutCTO.cto = nil
        #expect(withoutCTO.hireProblem(lead, by: link.ceo!, installedModels: [lead.model]) != nil)
        _ = try link.scheduleHire(worker, by: link.members[2].panelID, requestID: "worker", installedModels: [worker.model], now: Date())
        var third = worker
        third.name = "Third worker"
        #expect(link.hireProblem(third, by: link.members[2].panelID, installedModels: [worker.model]) == nil)
        #expect(link.hireProblem(third, by: link.members[3].panelID, installedModels: [worker.model]) == nil)
        // Older teams may have saved a worker without an explicit rank.
        link.members[4].rank = nil
        let reminder = try #require(link.stopReminder(for: link.members[4].panelID))
        #expect(try TeamRoleSkills().context(role: .worker).contains(reminder))
        let gone = try link.endStep(branch: link.members[2].panelID, by: link.ceo!, now: Date())
        #expect(Set(gone) == Set([link.members[2].panelID, link.members[4].panelID]))
        #expect(link.members.prefix(2).allSatisfy { $0.parking == nil })
        #expect(link.members[3].parking == nil && link.members[5].parking == nil)
        #expect(link.pendingHires.allSatisfy { $0.isFailed })
    }

    /// A prior layout gets one upgrade per current member and cancels rules queued by that build.
    @Test(arguments: [SessionLinkMessage.Kind.notice, .introduction])
    func replacementIsBoundedByTheFileUpgrade(_ kind: SessionLinkMessage.Kind) throws {
        let directory = try TestDirectory()
        let file = directory.url.appendingPathComponent("teams.json")
        var link = team()
        let old = SessionLinkMessage(id: "old", kind: kind, from: nil, to: link.ceo!, text: kind == .notice ? "The team's rules changed" : "Old launch rules", createdAt: .distantPast)
        link.log = [old]
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(SessionLinkDocument(links: [link]))) as? [String: Any])
        object["version"] = 15
        var teams = try #require(object["links"] as? [[String: Any]])
        var messages = try #require(teams[0]["log"] as? [[String: Any]])
        messages[0]["rulesVersion"] = 12
        teams[0]["log"] = messages
        object["links"] = teams
        try JSONSerialization.data(withJSONObject: object).write(to: file)
        let first = TraceLinksModel(fileURL: file)
        let upgraded = try #require(first.link(link.id))
        #expect(upgraded.log.count == link.log.count + link.currentMembers.count)
        #expect(upgraded.log[0].state == .cancelled(reason: "Retired rules notice; never typed."))
        #expect(upgraded.log.dropFirst().allSatisfy { $0.text.hasPrefix("From cmux: The team rules were replaced.") })
        #expect(TraceLinksModel(fileURL: file).link(link.id)?.log == upgraded.log)
        let saved = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        for retired in ["protocolVersion", "workingRulesVersion", "staffings", "drafts", "rulesVersion"] { #expect(!saved.contains("\"\(retired)\"")) }
    }

    /// Every role reads the research method and the proof reminder the app repeats, word for
    /// word, and only the CTO and the leads are told to send back a result without its proof.
    @Test func everyRoleCarriesTheResearchMethodAndTheProofReminder() throws {
        #expect(SessionLinkPrompt.proofReminder == "Prove every fact you share. Show the check, or mark it as a guess or an unknown. No time estimates.")
        for role in SessionLinkRole.allCases {
            let context = try TeamRoleSkills().context(role: role)
            #expect(context.contains("## Your user's research method, always\n"))
            #expect(context.contains("- " + SessionLinkPrompt.proofReminder + "\n"))
            #expect(context.contains("send back any result that lacks its proof") == [.cto, .technicalLead].contains(role))
        }
    }

    /// Only app-owned vmux files can be replaced; user skills and symlinks survive.
    @Test func installLeavesUserFilesAloneAndContextIsHookOnly() throws {
        let directory = try TestDirectory()
        let skills = TeamRoleSkills(home: directory.url)
        let protected = skills.path("vmux-worker", provider: .claude)
        try FileManager.default.createDirectory(at: protected.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "My worker skill".write(to: protected, atomically: true, encoding: .utf8)
        try skills.install()
        try skills.install()
        #expect(try String(contentsOf: protected, encoding: .utf8) == "My worker skill")
        for provider in SessionProvider.allCases {
            for name in ["vmux-team", "vmux-ceo", "vmux-cto", "vmux-lead", "vmux-worker"] { #expect(FileManager.default.fileExists(atPath: skills.path(name, provider: provider).path)) }
        }
        let context = try skills.context(role: .worker, workingRules: "Our own rules.")
        #expect(context.contains("Your user's own working rules\n\nOur own rules."))
        let link = team()
        let brief = SessionLinkPrompt(workspaceName: "Lab", teamFoldersRoot: "/teams", home: directory.url).introduction(for: link.members[4], in: link, reference: "internal", task: "Run tests.")
        #expect(brief.contains("vmux-worker") && brief.contains("vmux-team") && brief.contains("Member 2"))
        #expect(brief.contains("Run tests.") && brief.contains("Team folder:"))
        #expect(!brief.contains("Our own rules.") && !brief.contains("cmux hire"))
        // Origin contract v3: the reference is the brief's delivery id, in its envelope only.
        #expect(brief.hasPrefix("From cmux #internal: Your name is ") && brief.components(separatedBy: "internal").count == 2)
    }

    /// Changed role text asks running members to read their role once, even when the file's
    /// layout matches the bundled file. Identical text sends no notice.
    @Test func newRoleTextIsAnnouncedOnceToTheRunningMembers() throws {
        let directory = try TestDirectory()
        let skills = TeamRoleSkills(home: directory.url)
        #expect(try skills.install())
        #expect(try skills.install() == false)
        // A file an earlier build owned, with older text: replaced, and reported.
        let worker = skills.path("vmux-worker", provider: .codex)
        try ("Older worker rules\n\n<!-- vmux app-owned role skill -->\n").write(to: worker, atomically: true, encoding: .utf8)
        #expect(try skills.install())
        #expect(try String(contentsOf: worker, encoding: .utf8).contains("Older worker rules") == false)

        let file = directory.url.appendingPathComponent("teams.json")
        let link = team()
        let first = TraceLinksModel(fileURL: file)
        _ = try first.create(workspaceID: link.workspaceID, workspaceName: "w", members: link.members, brief: "", ceo: link.members[0].panelID)
        let model = TraceLinksModel(fileURL: file)
        let teamID = try #require(model.links.first?.id)
        let notices = { (model: TraceLinksModel) in
            model.link(teamID)?.log.filter { $0.kind == .notice && $0.text.hasPrefix(TraceLinksModel.rulesReplacedPrefix) } ?? []
        }
        #expect(notices(model).isEmpty)
        model.noteRoleTextChanged()
        #expect(Set(notices(model).map(\.to)) == Set(link.members.map(\.panelID)))
        // Saved at once, and never a second one while the first waits.
        model.noteRoleTextChanged()
        #expect(notices(TraceLinksModel(fileURL: file)).count == link.members.count)
    }
}
