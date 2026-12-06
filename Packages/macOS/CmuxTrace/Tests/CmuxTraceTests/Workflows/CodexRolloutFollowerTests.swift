import Foundation
import Testing
@testable import CmuxTrace

@Suite("Codex rollout follower")
struct CodexRolloutFollowerTests {
    private let sessionID = "019f8009-e41e-7d60-b66a-26d4ce1899e4"

    private func complete(_ message: String, at seconds: Int) -> String {
        #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"t","last_agent_message":"\#(message)","completed_at":"\#(seconds)"}}"#
    }

    @Test func aTurnEndsOnATaskCompleteAfterItsStartAndCarriesTheReply() async throws {
        let directory = try TestDirectory()
        let sessions = directory.url.appendingPathComponent("sessions")
        let follower = CodexRolloutFollower(sessionID: sessionID, sessionsFolder: sessions)
        #expect(await follower.turnEnded(since: 1_900_000_000_000) == false)

        let today = CodexRolloutFollower.recentDayFolders(around: Date())[0]
        let relative = "sessions/\(today)/rollout-2026-09-29T10-00-00-\(sessionID).jsonl"
        let path = try directory.write([
            #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t"}}"#,
            complete("old reply", at: 1_899_999_000),
        ], to: relative)
        try directory.write(["{}"], to: "sessions/\(today)/rollout-2026-09-29T10-00-00-another-id.jsonl")
        #expect(await follower.turnEnded(since: 1_900_000_000_000) == false)
        #expect(await follower.lastAssistantText == "old reply")

        try directory.append(complete("new reply", at: 1_900_000_060) + "\n", to: path)
        #expect(await follower.turnEnded(since: 1_900_000_000_000) == true)
        #expect(await follower.lastAssistantText == "new reply")
        #expect(await follower.turnEnded(since: 1_900_000_000_000) == false)
    }

    @Test func aResumedSessionSkipsItsEarlierTurns() async throws {
        let directory = try TestDirectory()
        let sessions = directory.url.appendingPathComponent("sessions")
        let path = try directory.write([complete("earlier", at: 1_900_000_100)], to: "sessions/2026/09/28/rollout-2026-09-28T10-00-00-\(sessionID).jsonl")
        let follower = CodexRolloutFollower(sessionID: sessionID, sessionsFolder: sessions, skipsExistingLines: true)
        #expect(await follower.turnEnded(since: 1_900_000_000_000) == false)
        try directory.append(complete("resumed", at: 1_900_000_200) + "\n", to: path)
        #expect(await follower.turnEnded(since: 1_900_000_000_000) == true)
        #expect(await follower.lastAssistantText == "resumed")
    }

    @Test func aKnownRolloutIsReadWithoutSearchingAndItsSizeReported() async throws {
        let directory = try TestDirectory()
        let path = try directory.write([complete("reply", at: 1_900_000_100)], to: "elsewhere/rollout-x-\(sessionID).jsonl")
        let follower = CodexRolloutFollower(sessionID: sessionID, sessionsFolder: directory.url.appendingPathComponent("sessions"), rolloutPath: path)
        #expect(await follower.locateRollout() == path)
        #expect(await follower.transcriptSize() == FileStamp(path: path)?.size)
        #expect(await follower.turnEnded(since: 1_900_000_000_000) == true)
    }

    @Test func theLinesMillisecondTimestampDatesTheTurnEnd() async throws {
        let directory = try TestDirectory()
        let line = { (stamp: String) in
            #"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"task_complete","last_agent_message":"ok","completed_at":1900000000}}"#
        }
        let path = try directory.write([line("2030-03-17T17:46:40.400Z")], to: "rollout-a-\(sessionID).jsonl")
        let late = CodexRolloutFollower(sessionID: sessionID, sessionsFolder: directory.url, rolloutPath: path)
        #expect(await late.turnEnded(since: 1_900_000_000_500) == false)

        try directory.write([line("2030-03-17T17:46:40.900Z")], to: "rollout-a-\(sessionID).jsonl")
        let onTime = CodexRolloutFollower(sessionID: sessionID, sessionsFolder: directory.url, rolloutPath: path)
        #expect(await onTime.turnEnded(since: 1_900_000_000_500) == true)
    }

    @Test func aCompletionWithoutTimestampCountsUntilTheEndOfItsSecond() async throws {
        let directory = try TestDirectory()
        let path = try directory.write([complete("ok", at: 1_900_000_000)], to: "rollout-b-\(sessionID).jsonl")
        let follower = CodexRolloutFollower(sessionID: sessionID, sessionsFolder: directory.url, rolloutPath: path)
        #expect(await follower.turnEnded(since: 1_900_000_000_500) == true)
    }

    @Test func recentDayFoldersAreSearchedBeforeTheWholeFolder() throws {
        let directory = try TestDirectory()
        let noon = try #require(ISO8601DateFormatter().date(from: "2026-09-29T12:00:00Z"))
        let folders = CodexRolloutFollower.recentDayFolders(around: noon)
        #expect(folders.contains("2026/09/29"))
        #expect(folders.contains("2026/09/28"))
        #expect(Set(folders).count == folders.count)

        let old = try directory.write(["{}"], to: "2026/01/02/rollout-2026-01-02T10-00-00-\(sessionID).jsonl")
        #expect(CodexRolloutFollower.rollout(of: sessionID, in: directory.url, around: noon, searchesEverywhere: false) == nil)
        #expect(CodexRolloutFollower.rollout(of: sessionID, in: directory.url, around: noon) == old)

        try directory.write(["{}"], to: "2026/09/29/rollout-2026-09-29T08-00-00-\(sessionID).jsonl")
        let newest = try directory.write(["{}"], to: "2026/09/29/rollout-2026-09-29T09-00-00-\(sessionID).jsonl")
        #expect(CodexRolloutFollower.rollout(of: sessionID, in: directory.url, around: noon, searchesEverywhere: false) == newest)
    }
}
