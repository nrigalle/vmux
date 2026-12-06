import Foundation
import Testing
@testable import CmuxTrace

@Suite("Transcript follower")
struct TranscriptFollowerTests {
    private func assistant(_ text: String, stop: String?, at timestamp: String) -> String {
        let reason = stop.map { "\"\($0)\"" } ?? "null"
        return #"{"type":"assistant","timestamp":"\#(timestamp)","message":{"stop_reason":\#(reason),"content":[{"type":"text","text":"\#(text)"}]}}"#
    }

    @Test func onlyNewCompleteLinesAfterTheTurnStartEndIt() async throws {
        let directory = try TestDirectory()
        let path = directory.url.appendingPathComponent("session.jsonl").path
        let follower = WorkflowTranscriptFollower(path: path)
        let since = try #require(JavaScriptDateParser().milliseconds(from: "2030-01-01T10:00:00.000Z") as Double?)

        #expect(await follower.turnEnded(since: since) == false)

        try directory.write([assistant("old answer", stop: "end_turn", at: "2030-01-01T09:59:00.000Z")], to: "session.jsonl")
        #expect(await follower.turnEnded(since: since) == false)
        #expect(await follower.lastAssistantText == "old answer")

        try directory.append(assistant("working", stop: "tool_use", at: "2030-01-01T10:00:05.000Z") + "\n", to: path)
        #expect(await follower.turnEnded(since: since) == false)

        let final = assistant("done", stop: "end_turn", at: "2030-01-01T10:01:00.000Z")
        try directory.append(String(final.prefix(40)), to: path)
        #expect(await follower.turnEnded(since: since) == false)
        try directory.append(String(final.dropFirst(40)) + "\n", to: path)
        #expect(await follower.turnEnded(since: since) == true)
        #expect(await follower.lastAssistantText == "done")
        #expect(await follower.turnEnded(since: since) == false)
    }
}
