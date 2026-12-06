// Tests the kept team record, folder permissions and unrestricted staff choices.
import Foundation
import Testing
@testable import CmuxTrace

@Suite("Team folder record")
struct TeamFolderRecordTests {
    /// An installed staff model is accepted regardless of rank tables or an absent effort.
    @Test func staffChoicesAreFree() {
        for rank in [SessionLinkRole.technicalLead, .worker] {
            for effort in ["ultra", ""] {
                let hire = SessionLinkHire(name: "Reader", rank: rank, provider: .codex, model: "other-model", effort: effort, role: "Read proof")
                #expect(SessionLinkHiringRule.standard.problem(in: hire, installedModels: ["other-model"]) == nil)
                #expect(SessionLinkHiringRule.standard.problem(in: hire, installedModels: []) == .modelNotInstalled("other-model"))
            }
        }
    }

    /// The readable name begins a kept README and existing reports survive a restart.
    @Test @MainActor func namedRecordSurvivesEndAndRestart() throws {
        let directory = try TestDirectory()
        let file = directory.url.appendingPathComponent("teams.json")
        let model = TraceLinksModel(fileURL: file)
        let id = try model.create(workspaceID: UUID(), workspaceName: "Workspace", members: [], brief: "Read the evidence.", projectName: "Lotus")
        let folder = try model.prepareTeamFolder(of: id)
        let readme = folder.appendingPathComponent("README.md")
        #expect(FileManager.default.fileExists(atPath: readme.path))
        if FileManager.default.fileExists(atPath: readme.path) {
            #expect(try String(contentsOf: readme, encoding: .utf8).components(separatedBy: "\n").first == "# Lotus")
            try "# Lotus\nCTO report: reader/proof.txt\n".write(to: readme, atomically: true, encoding: .utf8)
        }
        model.update(id) { $0.end() }
        let restored = TraceLinksModel(fileURL: file)
        #expect(try restored.prepareTeamFolder(of: id) == folder)
        #expect(try String(contentsOf: readme, encoding: .utf8) == "# Lotus\nCTO report: reader/proof.txt\n")
    }

    /// Omitting effort survives persistence and produces no launch setting.
    @Test func noEffortSurvivesPersistence() throws {
        let hire = SessionLinkHire(name: "Reader", rank: .worker, provider: .codex, model: "plain", effort: "", role: "Read")
        let restored = try JSONDecoder().decode(SessionLinkHire.self, from: JSONEncoder().encode(hire))
        #expect(restored == hire)
        #expect(restored.launchEffort == nil)
    }

    /// Separate members can save reports concurrently under the same kept team path.
    @Test @MainActor func concurrentReportsStayIndependent() async throws {
        let directory = try TestDirectory()
        let model = TraceLinksModel(fileURL: directory.url.appendingPathComponent("teams.json"))
        let id = UUID()
        let folder = try model.prepareTeamFolder(of: id)
        #expect(try model.teamFolderContext(of: id) == "Team folder: \(folder.path)")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for number in 0..<8 {
                group.addTask {
                    let member = folder.appendingPathComponent("member-\(number)")
                    try FileManager.default.createDirectory(at: member, withIntermediateDirectories: true)
                    try "proof-\(number)".write(to: member.appendingPathComponent("output.txt"), atomically: true, encoding: .utf8)
                }
            }
            try await group.waitForAll()
        }
        for number in 0..<8 {
            #expect(try String(contentsOf: folder.appendingPathComponent("member-\(number)/output.txt"), encoding: .utf8) == "proof-\(number)")
        }
    }

    /// Only the owner's missing directory write bit is granted; sibling modes stay unchanged.
    @Test @MainActor func repairsOnlyFolderOwnerWrite() throws {
        let directory = try TestDirectory()
        let model = TraceLinksModel(fileURL: directory.url.appendingPathComponent("teams.json"))
        let id = UUID()
        let folder = try model.prepareTeamFolder(of: id)
        let sibling = folder.deletingLastPathComponent().appendingPathComponent("other")
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: sibling.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sibling.path)
        }
        _ = try model.prepareTeamFolder(of: id)
        #expect((try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        #expect((try FileManager.default.attributesOfItem(atPath: sibling.path)[.posixPermissions] as? NSNumber)?.intValue == 0o500)
    }
    /// A link to another folder must not grant write access to that target.
    @Test @MainActor func refusesRedirectedTeamFolder() throws {
        let directory = try TestDirectory()
        let root = directory.url.appendingPathComponent("team-folders")
        let target = directory.url.appendingPathComponent("unrelated")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let id = UUID()
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(id.uuidString), withDestinationURL: target)
        let model = TraceLinksModel(fileURL: directory.url.appendingPathComponent("teams.json"))
        #expect(throws: SessionLinkError.self) { try model.prepareTeamFolder(of: id) }
    }

}
