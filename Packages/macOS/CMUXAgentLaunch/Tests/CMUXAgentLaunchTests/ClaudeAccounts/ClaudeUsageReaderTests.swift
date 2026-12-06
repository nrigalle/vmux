import CMUXAgentLaunch
import Foundation
import Testing

/// Step 2: the usage reader on step 0's real captures (allowed, rejected, no five_hour window)
/// and on the failure shapes amendment A must tell apart.
@Suite("ClaudeUsageReader")
struct ClaudeUsageReaderTests {
    typealias F = ClaudeAccountFixtures

    /// Known answers, one per login, from the haiku probes of 12 Nov.
    static let probeCases: [(line: String, rejected: Bool, used: Double, reset: Double)] = [
        (F.probeDefault, false, 0.59, F.resetDefault),
        (F.probeSlot1, true, 1, F.resetSlot1),
        (F.probeSlot2, true, 1, F.resetSlot2),
        (F.probeSlot3, false, 0, F.resetSlot3),
    ]

    @Test("Each probe capture reads its own 7-day use, reset and status", arguments: 0..<4)
    func probeCapturesRead(index: Int) throws {
        let known = Self.probeCases[index]
        let reading = try #require(ClaudeUsageReader.reading(streamJSONLines: ["{\"type\":\"system\"}", known.line, F.probeSlot1Result]))
        #expect(reading.rejected == known.rejected)
        #expect(reading.windows == [ClaudeUsageWindow(kind: "seven_day", utilization: known.used, resetsAt: known.reset)])
        #expect(reading.resetsAt == known.reset)
    }

    @Test("No five_hour window in the captures: the reading still works and invents none")
    func absentWindowIsNotInvented() throws {
        let reading = try #require(ClaudeUsageReader.reading(streamJSONLines: [F.probeSlot3]))
        #expect(!reading.windows.contains { $0.kind == "five_hour" })
        #expect(ClaudeAccountPicker().headroom(ClaudeAccountSlotState(reading: reading), now: F.captureTime) == 1)
    }

    /// The wrong solution step 2 must reject: a reader of the top-level `utilization` only.
    static func topLevelOnly(_ line: String) -> Double? {
        let event = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
        return ((event?["rate_limit_info"] as? [String: Any])?["utilization"] as? NSNumber)?.doubleValue
    }

    @Test("Negative control: a top-level-utilization reader misses the used-up slots")
    func topLevelReaderFails() throws {
        // The rejected captures carry no top-level utilization: that reader sees nothing used
        // (nil, read as plenty left), while the slot is at 100 %.
        #expect(Self.topLevelOnly(F.probeSlot1) == nil)
        #expect(Self.topLevelOnly(F.probeSlot2) == nil)
        let real = try #require(ClaudeUsageReader.reading(streamJSONLines: [F.probeSlot1]))
        #expect(real.windows.first?.utilization == 1)
        #expect(!ClaudeAccountPicker().isEligible(ClaudeAccountSlotState(reading: real), now: F.captureTime))
    }

    @Test("Probe classification: reading, dead login, no answer")
    func probeClassification() {
        #expect(ClaudeAccountProbe.classify([F.probeSlot1, F.probeSlot1Result]) == .reading(ClaudeUsageReader.reading(streamJSONLines: [F.probeSlot1])!))
        #expect(ClaudeAccountProbe.classify([#"{"type":"result","is_error":true,"result":"Not logged in · Please run /login"}"#]) == .needsLogin)
        #expect(ClaudeAccountProbe.classify([#"{"type":"result","is_error":true,"result":"ok"}"#]) == .failed("no rate_limit_event"))
        #expect(ClaudeAccountProbe.classify([]) == .failed("no output"))
    }

    @Test("Amendment A: the real weekly limit record is a usage limit with its reset")
    func realLimitRecord() {
        let failure = ClaudeUsageReader.lastFailure(transcriptLines: [F.transcriptUserPrompt, F.transcriptRealLimit])
        #expect(failure == .usageLimit(recordID: "b3af5b55-95a3-47c0-be52-b2931e47634c", resetsAt: F.resetSlot1, limitType: "seven_day", at: 1_794_496_406.598))
    }

    @Test("Amendment A: a burst 429, an overloaded server and a subagent's limit are not limits")
    func notRealLimits() {
        #expect(ClaudeUsageReader.lastFailure(transcriptLines: [F.transcriptBurst429]) == .other(recordID: "aaaaaaaa-0000-4000-8000-000000000429", error: "rate_limit"))
        #expect(ClaudeUsageReader.lastFailure(transcriptLines: [F.transcriptOverloaded]) == .other(recordID: "aaaaaaaa-0000-4000-8000-000000000529", error: "overloaded"))
        #expect(ClaudeUsageReader.lastFailure(transcriptLines: [F.transcriptSidechainLimit]) == nil)
    }

    @Test("A model limit counts as a limit of that account; a dead login is told apart")
    func modelLimitAndLogin() {
        guard case let .usageLimit(_, reset, type, _)? = ClaudeUsageReader.lastFailure(transcriptLines: [F.transcriptModelLimit]) else {
            Issue.record("model limit not read as a usage limit")
            return
        }
        #expect(reset == F.resetDefault && type == "seven_day_opus")
        #expect(ClaudeUsageReader.lastFailure(transcriptLines: [F.transcriptLoginDead]) == .loginDead(recordID: "aaaaaaaa-0000-4000-8000-000000000401", error: "authentication_failed", at: 1_794_499_200))
    }

    @Test("A Cloudflare block page is a network failure, never a dead login")
    func cloudflareBlockIsNotALogout() {
        // Live run 3 (13 Nov 2026): the record Claude wrote for a Cloudflare 403.
        let record = #"{"uuid":"aaaaaaaa-0000-4000-8000-000000000403","timestamp":"2026-11-13T09:49:33.113Z","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"authentication_failed","message":{"content":[{"type":"text","text":"Please run /login · API Error: 403 Attention Required! | Cloudflare"}]}}"#
        #expect(ClaudeUsageReader.lastFailure(transcriptLines: [record]) == .other(recordID: "aaaaaaaa-0000-4000-8000-000000000403", error: "network_block"))
        let probe = #"{"type":"result","is_error":true,"api_error_status":403,"result":"Please run /login · API Error: 403 Attention Required! | Cloudflare"}"#
        #expect(ClaudeAccountProbe.classify([probe]) == .failed("network block"))
    }

    @Test("A failure followed by a normal reply is over: nothing to move")
    func recoveredSession() {
        #expect(ClaudeUsageReader.lastFailure(transcriptLines: [F.transcriptRealLimit, F.transcriptLaterReply]) == nil)
        // Found by its id, the record still reads as it was (the app's verdict looks it up).
        #expect(ClaudeUsageReader.failure(recordID: "b3af5b55-95a3-47c0-be52-b2931e47634c", transcriptLines: [F.transcriptRealLimit, F.transcriptLaterReply]) != nil)
    }
}
