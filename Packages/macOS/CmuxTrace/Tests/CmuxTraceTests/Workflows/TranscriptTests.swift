import Foundation
import Testing
@testable import CmuxTrace

@Suite("Transcript turns")
struct TranscriptTests {
    private let since = JavaScriptDateParser().milliseconds(from: "2026-05-22T13:29:00.000Z")

    @Test(arguments: ["end_turn", "stop_sequence", "max_tokens", "refusal", "model_context_window_exceeded"])
    func turnEndingStopReasons(reason: String) {
        var tracker = TranscriptTurnTracker()
        let line = #"{"type":"assistant","message":{"stop_reason":"\#(reason)"},"timestamp":"2026-05-22T13:30:00.000Z"}"#
        let ended1 = tracker.consume([line], since: since)
        #expect(ended1)
    }

    @Test(arguments: ["tool_use", "pause_turn"])
    func midTurnStopReasons(reason: String) {
        var tracker = TranscriptTurnTracker()
        let line = #"{"type":"assistant","message":{"stop_reason":"\#(reason)"},"timestamp":"2026-05-22T13:30:00.000Z"}"#
        let ended2 = tracker.consume([line], since: since)
        #expect(!ended2)
    }

    @Test func linesBeforeTheTurnStartedAreIgnored() {
        var tracker = TranscriptTurnTracker()
        let old = #"{"type":"assistant","message":{"stop_reason":"end_turn"},"timestamp":"2026-05-22T13:28:03.000Z"}"#
        let ended3 = tracker.consume([old], since: since)
        #expect(!ended3)
        let ended4 = tracker.consume([#"{"type":"assistant","message":{"stop_reason":"tool_use"},"timestamp":"2026-05-22T13:30:00.000Z"}"#], since: 0)
        #expect(!ended4)
        let ended5 = tracker.consume([#"{"type":"assistant","stop_reason":"end_turn"}"#], since: since)
        #expect(!ended5)
        let ended6 = tracker.consume([#"{"type":"assistant","stop_reason":"end_turn","ts":1790000000000}"#], since: since)
        #expect(ended6)
        let ended7 = tracker.consume([#"{"event":"Stop","timestamp":"not a date"}"#], since: since)
        #expect(ended7)
        let ended8 = tracker.consume([#"{"event":null,"type":"Stop","timestamp":"2026-05-22T13:30:00Z"}"#], since: since)
        #expect(ended8)
    }

    @Test func theLastAssistantTextSurvivesToolOnlyLines() {
        var tracker = TranscriptTurnTracker()
        _ = tracker.consume([
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"first"},{"type":"text","text":"second"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"}]}}"#,
            #"{"type":"user","message":{"content":"not assistant"}}"#,
            #"{"role":"assistant","content":""}"#,
            "garbage",
        ], since: .infinity)
        #expect(tracker.lastAssistantText == "second")
        _ = tracker.consume([#"{"event":"AssistantText","text":"from event"}"#], since: .infinity)
        #expect(tracker.lastAssistantText == "from event")
    }

    @Test func datesParseLikeDateParse() {
        let parser = JavaScriptDateParser(localZone: TimeZone(identifier: "Europe/Paris")!)
        #expect(parser.milliseconds(from: "1970-01-01T00:00:00.000Z") == 0)
        #expect(parser.milliseconds(from: "1970-01-01T00:00:01.5Z") == 1_500)
        #expect(parser.milliseconds(from: "1970-01-02") == 86_400_000)
        #expect(parser.milliseconds(from: "1970-01-01T01:00:00+01:00") == 0)
        #expect(parser.milliseconds(from: "1970-01-01T01:00") == 0)
        #expect(parser.milliseconds(from: "yesterday").isNaN)
        #expect(parser.milliseconds(from: "2026-13-01T00:00:00Z").isNaN)
    }

    @Test func projectFoldersEncodeLikeClaudeCode() {
        #expect(ClaudeProjectFolder(workingDirectory: "/Users/me/my_app.v2").name == "-Users-me-my-app-v2")
        #expect(ClaudeProjectFolder(workingDirectory: "/tmp/é 😀").name == "-tmp-----")
    }

    @Test func poolFailuresAreSummarized() {
        #expect(PoolBlock.failureSummary(failures: [(2, "timeout"), (6, "wrong")], itemCount: 10) == "2/10 pool workers failed: #3: timeout · #7: wrong")
        var state = WorkflowRunState(starting: Fixtures.workflow([Fixtures.pool()]), runID: "r", startedAtMs: 0, cwd: "/w")
        state.applyStepStarted(blockID: "pool", at: 1)
        state.applyBlockSpawned(blockID: "pool", sessionID: "i1", promptSent: "p1", at: 2)
        state.applyBlockSpawned(blockID: "pool", sessionID: "i2", promptSent: "p2", at: 3)
        state.applyBlockSessionFinished(blockID: "pool", sessionID: "i2", output: "answer 2", at: 4)
        state.applyBlockSessionVerdict(blockID: "pool", sessionID: "i2", verdict: SessionVerdict(kind: .success, detail: "ok"))
        #expect(state.blocks[0].sessions[1].summary == "answer 2" && state.blocks[0].sessions[1].endedAtMs == 4)
        #expect(state.blocks[0].sessions[1].verdict?.kind == .success)
        #expect(state.blocks[0].sessions[0].endedAtMs == nil)
    }
}
