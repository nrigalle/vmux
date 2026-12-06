import Testing
@testable import CmuxTrace

@Suite("Prompts and judgements")
struct PromptTests {
    @Test func upstreamContextWrapsThePrompt() {
        var state = WorkflowRunState(starting: Fixtures.threeStep(), runID: "r", startedAtMs: 0, cwd: "/w")
        #expect(state.promptWithUpstream(for: "a", prompt: "Plan") == "Plan")
        state.applyBlockSpawned(blockID: "a", sessionID: "s", promptSent: "p", at: 0)
        state.applyBlockStopped(blockID: "a", at: 1)
        state.applyWorkerOutput(blockID: "a", output: "the plan")
        state.applyDecision(blockID: "a", decision: .success(summary: "Plan ready"), at: 2)
        #expect(state.promptWithUpstream(for: "b", prompt: "Apply the plan") == "<previous_steps>\n- Plan: the plan\n</previous_steps>\n\n<your_task>\nApply the plan\n</your_task>")
        #expect(state.promptWithUpstream(for: "a", prompt: "Plan") == "Plan")
    }

    @Test func judgeRepliesAreParsed() {
        #expect(OrchestratorDecision(parsing: "Thinking...\n  SUCCESS:  shipped it  \nFAILED: no") == .success(summary: "shipped it"))
        #expect(OrchestratorDecision(parsing: "FAILED: tests fail") == .failed(reason: "tests fail"))
        #expect(OrchestratorDecision(parsing: "NEEDS_INPUT: which branch?") == .needsInput(reason: "which branch?"))
        #expect(OrchestratorDecision(parsing: "LOOP_DONE: converged") == .loopDone(summary: "converged"))
        #expect(OrchestratorDecision(parsing: "success: lowercase") == .malformed)
        #expect(OrchestratorDecision(parsing: "") == .malformed)
        #expect(OrchestratorDecision.malformed == .needsInput(reason: "Orchestrator returned a malformed response. Manual review needed."))
    }

    @Test func judgePromptIsVerbatim() {
        let prompt = OrchestratorPrompt().prompt(taskGoal: "Ship it", conversationTail: "")
        #expect(prompt.hasPrefix("You are a Claude Trace workflow orchestrator. Your job is to judge whether the previous worker step completed its assigned task.\n\nYou will be given"))
        #expect(prompt.hasSuffix("<task_goal>\nShip it\n</task_goal>\n\n<worker_conversation_tail>\n(no events captured)\n</worker_conversation_tail>\n\nNow respond with EXACTLY ONE line matching one of the formats above."))
        #expect(prompt.contains("LOOP_DONE: <one sentence summary of the final loop result>\n\n<task_goal>"))
    }

    @Test func digestCondensesTranscriptLines() {
        let lines = [
            #"{"type":"user","message":{"content":"Please ship"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"On it"},{"type":"tool_use","name":"Bash","input":{"command":"git push","b":1}},{"type":"thinking","thinking":"x"}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","content":"pushed"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":null}]}}"#,
            "not json at all",
            "   ",
            #"[1,2]"#,
            #"{"message":"flat"}"#,
        ]
        let digest = ConversationDigest().digest(of: lines)
        #expect(digest == [
            "user: Please ship",
            #"assistant: On it [tool: Bash {"command":"git push","b":1}]"#,
            #"user: [tool result: "pushed"]"#,
            "assistant: [tool: null {}]",
            "not json at all",
            "event",
            "event",
        ].joined(separator: "\n"))
    }

    @Test func digestKeepsTheTailWithinBounds() {
        let big = String(repeating: "x", count: 5_000)
        let lines = (0..<200).map { #"{"type":"assistant","message":{"content":"\#($0) \#(big)"}}"# }
        let digest = ConversationDigest().digest(of: lines)
        #expect(digest.utf16Length == ConversationDigest.maxCharacters)
        #expect(digest.hasSuffix(String(repeating: "x", count: 100)))
        #expect(digest.contains("assistant: 199 "))
        #expect(!digest.contains("assistant: 79 "))
    }
}
