import Foundation
import Testing
@testable import CmuxTrace

/// Which team a terminal or a conversation belongs to, read from every team record the app keeps.
@MainActor
@Suite("Known team members")
struct KnownTeamMemberTests {
    /// Every record format names its members: a bare list with a text session id, a document with
    /// "links" and a let-go member's session, and a history team line. A bad member, a file that
    /// is not JSON and the older-file record spoil nothing else.
    @Test func everyRecordFormatNamesItsMembers() throws {
        let directory = try TestDirectory()
        let bare = UUID(), document = UUID(), history = UUID()
        let (barePanel, documentPanel, parkedPanel, historyPanel) = (UUID(), UUID(), UUID(), UUID())
        let files: [(String, String)] = [
            ("links-a.json", """
                [{"id": "\(bare.uuidString)", "members": [{"panelID": "\(barePanel.uuidString)", "sessionID": "codex:thread-9"}]}]
                """),
            ("teams-a.v12-1.json", """
                {"version": 12, "links": [{"id": "\(document.uuidString)", "members": [
                  {"panelID": 7},
                  {"panelID": "\(documentPanel.uuidString)", "sessionID": {"provider": "claude", "nativeID": "AB-1"}},
                  {"panelID": "\(parkedPanel.uuidString)", "parking": {"sessionID": {"provider": "claude", "nativeID": "parked-2"}}}]}]}
                """),
            ("\(history.uuidString).jsonl", """
                {"message": {"id": "000000000001", "text": "hello"}}
                {"team": {"id": "\(history.uuidString)", "members": [{"panelID": "\(historyPanel.uuidString)"}]}}
                """),
            ("teams-a.older-file.json", #"{"note": "x", "olderFile": "links-a.json", "outcome": "moved", "teams": 2}"#),
            ("teams-a.v13-2.json", "not json"),
        ]
        for (name, text) in files { try Data(text.utf8).write(to: directory.url.appendingPathComponent(name)) }

        let known = TraceLinksModel.readKnownMembers(files.map { directory.url.appendingPathComponent($0.0) })
        #expect(known[barePanel.uuidString.lowercased()] == bare)
        #expect(known["thread-9"] == bare)
        #expect(known[documentPanel.uuidString.lowercased()] == document)
        #expect(known["ab-1"] == document)
        #expect(known[parkedPanel.uuidString.lowercased()] == document)
        #expect(known["parked-2"] == document)
        #expect(known[historyPanel.uuidString.lowercased()] == history)
        #expect(known.count == 7)
    }

    /// A model finds a member that only its record files name, by pane or by conversation in any
    /// case, and nothing for a stranger. The teams file's copies and the history folder count.
    @Test func aModelFindsAMemberThatOnlyItsFilesName() throws {
        let directory = try TestDirectory()
        let history = directory.url.appendingPathComponent("history", isDirectory: true)
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        let copied = UUID(), archived = UUID(), copiedPanel = UUID(), archivedPanel = UUID()
        try Data("""
            {"version": 12, "links": [{"id": "\(copied.uuidString)", "members": [
              {"panelID": "\(copiedPanel.uuidString)", "sessionID": {"provider": "claude", "nativeID": "5b736c13-9ef0"}}]}]}
            """.utf8).write(to: directory.url.appendingPathComponent("teams-b.v12-1.json"))
        try Data("""
            {"team": {"id": "\(archived.uuidString)", "members": [{"panelID": "\(archivedPanel.uuidString)"}]}}
            """.utf8).write(to: history.appendingPathComponent("\(archived.uuidString).jsonl"))
        let model = TraceLinksModel(fileURL: directory.url.appendingPathComponent("teams-b.json"))
        let files = TraceLinksModel.KnownMemberFiles(linksFile: directory.url.appendingPathComponent("teams-b.json"), olderFile: nil, historyFolder: history)
        #expect(Set(files.urls.map(\.lastPathComponent)) == ["teams-b.v12-1.json", "\(archived.uuidString).jsonl"])

        #expect(model.team(ofMemberPanel: copiedPanel, session: nil) == copied)
        #expect(model.team(ofMemberPanel: UUID(), session: "5B736C13-9EF0") == copied)
        #expect(model.team(ofMemberPanel: UUID(), session: "someone-else") == nil)
        let withHistory = TraceLinksModel(fileURL: directory.url.appendingPathComponent("teams-c.json"), historyFolder: history)
        #expect(withHistory.team(ofMemberPanel: archivedPanel, session: nil) == archived)
    }

    /// On a copy of a person's saved state (`REAL_STATE_FOR_MEMBERSHIP`: a folder with `cmux-trace`
    /// holding the teams files and `cmux` holding the session snapshots; `REAL_STATE_BUNDLE` names
    /// the app), counts the restored agent terminals each team record names and the ones none
    /// names, from the files the app reads, and the time the records take to read. Reads only;
    /// skipped without the variable.
    @Test func countRestoredAgentsOfACopiedState() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let root = environment["REAL_STATE_FOR_MEMBERSHIP"] else { return }
        let bundle = environment["REAL_STATE_BUNDLE"] ?? "com.cmuxterm.app.staging.vmux"
        let teams = URL(fileURLWithPath: root).appendingPathComponent("cmux-trace")
        // The record files the app looks in for this bundle, chosen as the app chooses them.
        let files = TraceLinksModel.KnownMemberFiles(
            linksFile: teams.appendingPathComponent("teams-\(bundle).json"),
            olderFile: teams.appendingPathComponent("links-\(bundle).json"),
            historyFolder: teams.appendingPathComponent("team-history-\(bundle)", isDirectory: true))
        let urls = files.urls
        let started = Date()
        var known = TraceLinksModel.readKnownMembers(urls)
        let seconds = Date().timeIntervalSince(started)
        // The panes a bring back opened, from the staffing records: a list of pane, record pairs.
        for name in try FileManager.default.contentsOfDirectory(atPath: teams.path) where name == "hires-\(bundle)-staffing.json" {
            let pairs = try JSONSerialization.jsonObject(with: Data(contentsOf: teams.appendingPathComponent(name))) as? [Any] ?? []
            for index in stride(from: 0, to: pairs.count - 1, by: 2) {
                guard let pane = pairs[index] as? String,
                      let team = ((pairs[index + 1] as? [String: Any])?["linkID"] as? String).flatMap(UUID.init(uuidString:)) else { continue }
                known[pane.lowercased()] = team
            }
        }
        let sessions = URL(fileURLWithPath: root).appendingPathComponent("cmux")
        for name in try FileManager.default.contentsOfDirectory(atPath: sessions.path).filter({ $0.hasPrefix("session-\(bundle)") }).sorted() {
            let data = try Data(contentsOf: sessions.appendingPathComponent(name))
            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            var agents: [(panel: String, session: String, title: String)] = []
            for window in object["windows"] as? [[String: Any]] ?? [] {
                let workspaces = (window["tabManager"] as? [String: Any])?["workspaces"] as? [[String: Any]] ?? []
                for panel in workspaces.flatMap({ $0["panels"] as? [[String: Any]] ?? [] }) {
                    let terminal = panel["terminal"] as? [String: Any]
                    let agent = terminal?["agent"] as? [String: Any]
                    let binding = terminal?["resumeBinding"] as? [String: Any]
                    guard let session = agent?["sessionId"] as? String ?? binding?["checkpointId"] as? String else { continue }
                    agents.append((panel["id"] as? String ?? "", session, panel["title"] as? String ?? ""))
                }
            }
            let unknown = agents.filter { known[$0.panel.lowercased()] == nil && known[$0.session.lowercased()] == nil }
            print("membership \(name): agent terminals \(agents.count), named by a team record \(agents.count - unknown.count), unknown \(unknown.count)")
            for agent in unknown { print("membership unknown: panel \(agent.panel) session \(agent.session) title \(agent.title)") }
        }
        print("membership records: files \(urls.map(\.lastPathComponent).sorted()), member keys \(known.count), read in \(String(format: "%.3f", seconds)) s")
    }
}
