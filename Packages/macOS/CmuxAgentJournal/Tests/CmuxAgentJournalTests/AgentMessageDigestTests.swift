import Foundation
import Testing
@testable import CmuxAgentJournal

// Team-tune (7 Dec 2026): the lead digest the app's team notifier posts says how to act on it and
// never asks for an answer to its sender. On main 8fecddcf59b it was a `note` from `vmux-team`,
// rendered with "Answer with: cmux team send vmux-team", and vmux-team is no seat: a lead that
// answered got a refusal (owner relay, 7 Dec 13:54Z). Pure string work, well under a second.

@Suite("AgentMessageDigest")
struct AgentMessageDigestTests {
    /// The digest as the app posts it (Sources/VmuxTeam/VmuxTeamNotifier.swift `post`).
    private func digest() -> AgentMessageDraft {
        AgentMessageDraft(
            senderName: "vmux-team",
            recipientSurfaceId: "lead-pane",
            body: "VMUX TEAM 13:53Z. Plan: none set (cmux team plan set FILE).\nNEEDS YOU NOW\n- B1 idle 11m, owes b1 [B1|idle-owes|b1]",
            kind: "digest",
            team: "/teams/T1",
            coalesceKey: "vmux-team-digest"
        )
    }

    @Test("A digest says how to act and asks no answer to vmux-team; a seat's message keeps its reply line")
    func digestHasNoReplyToTheNotifier() throws {
        let store = AgentMessageStore(fileURL: nil, makeId: { "id-d" })
        let message = try store.append(digest())
        let text = [message].agentPromptText
        #expect(!text.contains("cmux team send vmux-team"), "vmux-team is no seat: \(text)")
        #expect(text.hasPrefix("[vmux team digest] from Vmux's team notifier\nMessage id: id-d\n"))
        #expect(text.contains("answer a seat with: cmux team send <SEAT> \"<text>\""))
        #expect(text.contains("close a line with: cmux team ack <key>"))
        #expect(!message.isCheckedTeamOrder && !text.contains("vmux team order"))
        #expect(text.hasSuffix("- B1 idle 11m, owes b1 [B1|idle-owes|b1]\n--- end of message id-d ---"))

        let seat = try store.append(AgentMessageDraft(senderName: "B1", senderSurfaceId: "b1-pane", recipientSurfaceId: "lead-pane", body: "staged",
                                                     kind: "note", team: "/teams/T1"))
        #expect([seat].agentPromptText.contains("Answer with: cmux team send B1 \"<text>\""), "a real seat's message keeps its reply line")
    }
}
