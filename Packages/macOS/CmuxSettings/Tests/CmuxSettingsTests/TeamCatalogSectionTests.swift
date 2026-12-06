import CmuxSettings
import Foundation
import Testing

/// `team.mcp` (DESIGN.md §1 MCP server, unit 6): the cmux.json key that decides which agent
/// launches get the team tools. Counter-examples: a default other than `all` (DESIGN.md §1, the
/// lead's 21:29Z answer), a key at another path, a value in cmux.json not read back.
@Suite("TeamCatalogSection")
struct TeamCatalogSectionTests {
    /// The key is `team.mcp`, default `all`, listed in the catalog.
    @Test func keyAndDefault() {
        let key = SettingCatalog().team.mcp
        #expect(key.id == "team.mcp")
        #expect(key.defaultValue == "all")
    }

    /// A value written in cmux.json is the store's snapshot; with no file, the default.
    @Test func readFromConfigFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("team-mcp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("cmux.json")
        let key = SettingCatalog().team.mcp
        #expect(JSONConfigStore(fileURL: file).snapshotValue(for: key) == "all")
        try Data(#"{"team": {"mcp": "off"}}"#.utf8).write(to: file)
        #expect(JSONConfigStore(fileURL: file).snapshotValue(for: key) == "off")
        try Data(#"{"team": {"mcp": "team"}}"#.utf8).write(to: file)
        #expect(JSONConfigStore(fileURL: file).snapshotValue(for: key) == "team")
    }
}
