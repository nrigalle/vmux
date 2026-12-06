// Tests readable team names in the hub.
import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

@Suite("Team folder UI")
struct TeamFolderUITests {
    /// A kept team name identifies both current and ended teams.
    @Test @MainActor func teamNameOutlivesItsMembers() {
        var team = SessionLink(workspaceID: UUID(), members: [], brief: "Read proof", createdAt: Date())
        team.projectName = "Lotus"
        #expect(LinkPanelTitle.name(of: team) == "Lotus")
        team.end()
        #expect(LinkPanelTitle.name(of: team) == "Lotus")
    }
    /// Both states use the same folder opener without opening Finder during tests.
    @Test @MainActor func openCurrentAndPastTeamFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("team-folder-ui-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("teams.json")
        let model = TraceLinksModel(fileURL: file)
        let id = try model.create(workspaceID: UUID(), workspaceName: "Lotus", members: [], brief: "Read")
        var opened: [URL] = []
        try HubTeamFolderAction(links: model).open(id) { opened.append($0); return true }
        model.update(id) { $0.end() }
        let restored = TraceLinksModel(fileURL: file)
        try HubTeamFolderAction(links: restored).open(id) { opened.append($0); return true }
        #expect(opened.count == 2)
        #expect(opened[0] == opened[1])
        #expect(opened[0].lastPathComponent == id.uuidString)
        #expect(throws: CocoaError.self) {
            try HubTeamFolderAction(links: restored).open(id) { _ in false }
        }
    }

}
