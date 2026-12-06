import Foundation
import Testing
@testable import CmuxTrace

/// Restored brain rights come from persisted seats, never a role label or an environment value.
@MainActor
@Suite("Team brain seat restore")
struct TeamBrainSeatTests {
    /// Current, copied and archived records keep the CEO exception before full history is loaded.
    @Test(arguments: ["bare", "copy", "history"], SessionLinkRights.allCases)
    func diskOnlySeatLookupKeepsTheCEO(_ format: String, _ rights: SessionLinkRights) throws {
        let directory = try TestDirectory()
        let team = UUID(), ceo = UUID(), other = UUID()
        let record = """
        {"id":"\(team)","ceo":"\(ceo)","launchMode":"\(rights.rawValue)","members":[
          {"panelID":"\(ceo)","rank":"worker","sessionID":"codex:ceo-thread"},
          {"panelID":"\(other)","rank":"ceo","sessionID":"codex:other-thread"}]}
        """
        let file = directory.url.appendingPathComponent("teams.json")
        let history = directory.url.appendingPathComponent("history")
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        switch format {
        case "bare":
            try Data("[\(record)]".utf8).write(to: file)
        case "copy":
            try Data("{\"links\":[\(record)]}".utf8).write(to: directory.url.appendingPathComponent("teams.backup.json"))
        default:
            let compact = try JSONSerialization.data(withJSONObject: ["team": JSONSerialization.jsonObject(with: Data(record.utf8))])
            try (compact + Data([0x0A])).write(to: history.appendingPathComponent("\(team).jsonl"))
        }
        let model = TraceLinksModel(fileURL: file, historyFolder: history)
        #expect(model.isCEO(ofMemberPanel: ceo, session: nil))
        #expect(model.launchRights(ofMemberPanel: ceo, session: nil) == rights)
        #expect(model.launchRights(ofMemberPanel: UUID(), session: "other-thread") == rights)
        #expect(model.isCEO(ofMemberPanel: UUID(), session: "CEO-THREAD"))
        #expect(!model.isCEO(ofMemberPanel: other, session: nil))
        #expect(!model.isCEO(ofMemberPanel: UUID(), session: "other-thread"))
        #expect(!model.isCEO(ofMemberPanel: UUID(), session: "unknown"))
    }
    /// An unreadable seat cannot hide a known member from the launch block.
    @Test func malformedSeatNeverMakesAKnownMemberOrdinary() throws {
        let directory = try TestDirectory()
        let team = UUID(), panel = UUID()
        let file = directory.url.appendingPathComponent("teams.json")
        try Data("""
        [{"id":"\(team)","ceo":7,"launchMode":false,"members":[{"panelID":"\(panel)","rank":"ceo"}]}]
        """.utf8).write(to: file)
        let model = TraceLinksModel(fileURL: file)
        #expect(model.team(ofMemberPanel: panel, session: nil) == team)
        #expect(!model.isCEO(ofMemberPanel: panel, session: nil))
        #expect(model.launchRights(ofMemberPanel: panel, session: nil) != nil)
    }

}
