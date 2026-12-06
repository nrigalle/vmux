import Foundation
import Testing
@testable import CmuxTrace

@Suite("Conversation reader")
struct ConversationReaderTests {
    private let fixtures = TranscriptFixtures()

    @Test func claudeTurnsSkipInjectedTextAndMergeReplyBlocks() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.claudeUser("<command-name>/model</command-name>", at: "2026-09-28T10:00:00.000Z"),
            fixtures.claudeUser("Ship it", at: "2026-09-28T10:00:01.000Z"),
            fixtures.claudeAssistant(id: "m1", at: "2026-09-28T10:00:02.000Z", output: 5),
            fixtures.claudeAssistant(id: "m1", at: "2026-09-28T10:00:03.000Z", output: 9),
            fixtures.claudeToolResult(at: "2026-09-28T10:00:04.000Z", bytes: 10),
        ], to: "t.jsonl")
        let excerpt = try ConversationReader().read(path: path)
        #expect(excerpt.turns == [
            ConversationTurn(role: .user, text: "Ship it"),
            ConversationTurn(role: .assistant, text: "ok\n\nok"),
        ])
        #expect(excerpt.isTruncated == false)
    }

    @Test func codexTurnsReadBothFormatsOnce() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            fixtures.codexLegacyUserMessage("Review the reader", at: "2026-09-28T10:00:00.000Z"),
            fixtures.codexUserItem("Review the reader", at: "2026-09-28T10:00:00.100Z"),
            fixtures.codexCompacted(containing: "old history", at: "2026-09-28T10:00:01.000Z"),
        ], to: "rollout.jsonl")
        #expect(try ConversationReader().read(path: path).turns == [ConversationTurn(role: .user, text: "Review the reader")])
    }

    @Test func limitsKeepTheLatestTurnsAndCutLongTexts() throws {
        let directory = try TestDirectory()
        var lines: [String] = []
        for index in 0..<5 {
            lines.append(fixtures.claudeUser("prompt \(index) " + String(repeating: "é", count: 20), at: "2026-09-28T10:00:0\(index).000Z"))
            lines.append(fixtures.claudeAssistant(id: "m\(index)", at: "2026-09-28T10:00:0\(index).500Z"))
        }
        let path = try directory.write(lines, to: "t.jsonl")
        let excerpt = try ConversationReader(maxTurns: 3, maxCharactersPerTurn: 12).read(path: path)
        #expect(excerpt.isTruncated)
        #expect(excerpt.turns.count == 3)
        #expect(excerpt.turns[1].text == "prompt 4 ééé…")
    }
}
