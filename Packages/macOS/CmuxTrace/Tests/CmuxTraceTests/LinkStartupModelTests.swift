import Foundation
import Testing
@testable import CmuxTrace

/// The startup's organization through the links model: what is decided is on disk before it
/// answers, and a VAS starts with its two seats in one save.
@MainActor
@Suite("The startup through the model")
struct LinkStartupModelTests {
    private let ceo = UUID()
    private let cto = UUID()
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private let installed: Set<String> = ["claude-opus-5-5", "gpt-6-astra", "gpt-6.1-sol"]

    /// The two seats a VAS starts with, as the app creates their sessions.
    private var seats: [SessionLinkMember] {
        [
            SessionLinkMember(panelID: ceo, sessionID: nil, provider: .codex, name: "CEO", role: "Agrees plans and reports."),
            SessionLinkMember(panelID: cto, sessionID: nil, provider: .claude, name: "CTO", role: "Runs the technical leads."),
        ]
    }

    private func setWritable(_ isWritable: Bool, _ directory: TestDirectory) throws {
        try FileManager.default.setAttributes([.posixPermissions: isWritable ? 0o755 : 0o555], ofItemAtPath: directory.url.path)
    }

    /// The team as a launch of the app would read it from the file.
    private func onDisk(_ file: URL, _ linkID: UUID) throws -> SessionLink {
        let launched = TraceLinksModel(fileURL: file, now: { [now] in now })
        return try #require(launched.link(linkID))
    }

    @Test func aVASQueuesBothSeatIntroductionsBeforeTheOwnersBrief() throws {
        let directory = try TestDirectory()
        let file = directory.url.appendingPathComponent("teams.json")
        let model = TraceLinksModel(fileURL: file, now: { [now] in now })
        // Briefs are prepared before either provider starts; the team save queues both.
        let given = model.introductionsForLaunch(workspaceName: "Lab", members: seats, brief: "Ship the CSV export.", ceo: ceo, cto: cto)
        #expect(Set(given.keys) == [ceo, cto] && !FileManager.default.fileExists(atPath: file.path))
        let linkID = try model.create(
            workspaceID: UUID(), workspaceName: "Lab", members: seats, brief: "Ship the CSV export.", ceo: ceo, cto: cto, introducedAtLaunch: given
        )
        var link = try onDisk(file, linkID)
        #expect(link.ceo == ceo && link.cto == cto && link.leads.map(\.name) == ["CEO", "CTO"])
        // Each provider must save its introduction before the owner's brief follows.
        let introductions = link.log.filter { $0.kind == .introduction }
        #expect(introductions.map(\.id) == [given[ceo]!.reference, given[cto]!.reference])
        #expect(introductions.map(\.text) == [given[ceo]!.text, given[cto]!.text])
        #expect(introductions.first { $0.to == ceo }?.state == .queued)
        #expect(introductions.first { $0.to == cto }?.state == .queued)
        #expect(link.log.count == 3)
        #expect(link.nextDelivery(to: ceo)?.id == given[ceo]?.reference)
        link.markSent(given[ceo]!.reference, at: now)
        #expect(link.nextDelivery(to: ceo)?.kind == .ownerMessage && link.nextDelivery(to: cto)?.id == given[cto]?.reference)
        // A CTO that is none of the members, or the CEO itself, starts no team.
        for seat in [UUID(), ceo] {
            #expect(throws: SessionLinkError.unknownMember(name: "", members: ["CEO", "CTO"])) {
                try model.create(workspaceID: UUID(), workspaceName: "Lab", members: seats, brief: "", ceo: ceo, cto: seat)
            }
        }
    }

}

/// A clock a test moves by hand.
private final class TestClock {
    var date: Date

    init(_ date: Date) {
        self.date = date
    }
}
