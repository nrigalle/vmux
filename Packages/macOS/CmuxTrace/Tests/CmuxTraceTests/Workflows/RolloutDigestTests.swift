import Testing
@testable import CmuxTrace

@Suite("Rollout digest")
struct RolloutDigestTests {
    @Test func onlyTheConversationIsKeptInTheTranscriptDigestShape() {
        let lines = [
            #"{"timestamp":"2026-09-29T09:00:00.000Z","type":"session_meta","payload":{"id":"s"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"developer","content":[{"type":"input_text","text":"rules"}]}}"#,
            ##"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"# AGENTS.md instructions"}]}}"##,
            #"{"type":"event_msg","payload":{"type":"user_message","message":"Fix the login bug"}}"#,
            #"{"type":"response_item","payload":{"type":"reasoning","summary":[{"type":"summary_text","text":"thinking"}]}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Looking at auth."}]}}"#,
            #"{"type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"rg login\"}"}}"#,
            #"{"type":"response_item","payload":{"type":"function_call_output","output":"auth.swift:12"}}"#,
            #"{"type":"response_item","payload":{"type":"custom_tool_call","name":"apply_patch","input":"*** Begin Patch"}}"#,
            #"{"type":"response_item","payload":{"type":"custom_tool_call_output","output":[{"type":"input_text","text":"Success"}]}}"#,
            #"{"type":"response_item","payload":{"type":"custom_tool_call","name":"exec","input":"await tools.exec_command({cmd:'swift test'})"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed","item":{"type":"CommandExecution","command":["/bin/zsh","-lc","swift test"],"parsed_cmd":[{"type":"unknown","cmd":"swift test"}],"exit_code":1}}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed","item":{"type":"FileChange","changes":{"b.swift":{"type":"update"},"a.swift":{"type":"add"}}}}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed","item":{"type":"McpToolCall","server":"brain","tool":"brain_search","arguments":{"query":"x"}}}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed","item":{"type":"Reasoning","summary_text":["x"]}}}"#,
            #"{"type":"event_msg","payload":{"type":"task_complete","last_agent_message":"Done"}}"#,
            "not json",
        ]
        #expect(ConversationDigest().digest(ofRollout: lines) == [
            "user: Fix the login bug",
            "assistant: Looking at auth.",
            #"assistant: [tool: exec_command {"cmd":"rg login"}]"#,
            "tool: [tool result: auth.swift:12]",
            "assistant: [tool: apply_patch *** Begin Patch]",
            "tool: [tool result: Success]",
            "tool: [command: swift test exit 1]",
            "tool: [edited: a.swift, b.swift]",
            #"tool: [tool: brain.brain_search {"query":"x"}]"#,
        ].joined(separator: "\n"))
    }

    @Test func aRolloutFileIsDigestedAsARollout() throws {
        let directory = try TestDirectory()
        let path = try directory.write([
            #"{"type":"event_msg","payload":{"type":"user_message","message":"Ship it"}}"#,
        ], to: "rollout-2026-09-29T10-00-00-019f8009-e41e-7d60-b66a-26d4ce1899e4.jsonl")
        let claude = try directory.write([#"{"type":"user","message":{"content":"Ship it"}}"#], to: "019f8009.jsonl")
        #expect(ConversationDigest().digest(ofTranscriptAt: path) == "user: Ship it")
        #expect(ConversationDigest().digest(ofTranscriptAt: claude) == "user: Ship it")
    }

    @Test func theKeptLinesAreCountedAmongConversationLinesOnly() {
        let noise = #"{"type":"event_msg","payload":{"type":"token_count"}}"#
        let lines = (0..<200).flatMap { index in
            [noise, #"{"type":"event_msg","payload":{"type":"user_message","message":"prompt \#(index)"}}"#]
        }
        let digest = ConversationDigest().digest(ofRollout: lines)
        #expect(digest.split(separator: "\n").count == ConversationDigest.maxLines)
        #expect(digest.hasSuffix("user: prompt 199"))
        #expect(digest.hasPrefix("user: prompt \(200 - ConversationDigest.maxLines)"))
    }
}
