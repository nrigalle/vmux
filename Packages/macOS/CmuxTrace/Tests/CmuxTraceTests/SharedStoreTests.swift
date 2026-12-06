import Foundation
import Testing
@testable import CmuxTrace

@Suite("Shared pins and names")
struct SharedStoreTests {
    private let claude = SessionID(provider: .claude, nativeID: "3a62c323-f105-4ba1-998d-89718e7ef034")
    private let codex = SessionID(provider: .codex, nativeID: "01a0e87b-2766-78d2-80ed-11707e474201")

    @Test func pinsUseClaudeTraceKeysAndSurviveExternalEdits() async throws {
        let directory = try TestDirectory()
        let url = directory.url.appendingPathComponent("session-pins.json")
        let store = SessionPinStore(fileURL: url)
        try await store.setPinned(true, for: claude)
        try await store.setPinned(true, for: codex)
        let stored = try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
        #expect(stored == [claude.storageKey, "codex:\(codex.nativeID)"])

        try Data(#"["\#(codex.storageKey)"]"#.utf8).write(to: url)
        #expect(await store.pinnedSessions() == [codex])
        try await store.setPinned(false, for: codex)
        #expect(await store.pinnedSessions().isEmpty)
    }

    @Test func namesTrimAndClearToTheAutomaticTitle() async throws {
        let directory = try TestDirectory()
        let store = SessionNameStore(fileURL: directory.url.appendingPathComponent("session-names.json"))
        try await store.setName("  Release audit  ", for: codex)
        #expect(await store.names() == [codex: "Release audit"])
        try await store.setName("   ", for: codex)
        #expect(await store.names().isEmpty)
    }

    @Test func corruptFilesReadAsEmpty() async throws {
        let directory = try TestDirectory()
        let url = directory.url.appendingPathComponent("session-pins.json")
        try Data("{not json".utf8).write(to: url)
        #expect(await SessionPinStore(fileURL: url).pinnedSessions().isEmpty)
    }
}
