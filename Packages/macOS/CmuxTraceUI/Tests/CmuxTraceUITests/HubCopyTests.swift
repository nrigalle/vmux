import AppKit
import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

// Item 58 (9 Oct 12:04): a simple way to copy one message or the whole conversation.
// A message copies as its source, the Markdown as written; a
// conversation as plain Markdown, oldest first, with who wrote to whom and when, no internal id.

@MainActor
struct HubCopyTests {
    /// English, UTC, so the dates read the same everywhere.
    private var format: TraceFormat {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return TraceFormat(locale: Locale(identifier: "en_US"), calendar: calendar)
    }

    private let day = Date(timeIntervalSince1970: 1_791_504_000) // 9 Oct 2026, 00:00 UTC

    @Test func aMessageCopiesAsItsSource() {
        let source = "**Result.** The rate is $r_k$:\n\n| a | b |\n|---|---|\n| 1 | 2 |"
        let post = HubMessageWordsTests.post(source)
        #expect(HubConversationCopy.source(of: post) == source)
        let pasteboard = NSPasteboard.withUniqueName()
        // The sandbox may expose no pasteboard service; source copying is still checked above.
        guard pasteboard.setString("clipboard availability check", forType: .string) else { return }
        #expect(HubMessageClipboard(pasteboard: pasteboard).copy(HubConversationCopy.source(of: post)))
        #expect(pasteboard.string(forType: .string) == source)
    }

    @Test func aConversationCopiesAsMarkdownOldestFirst() throws {
        var team = HubMockupTeam()
        let line = SessionLinkConversation(agents: [team.backend])
        team.post(from: nil, to: [team.backend], "Why is Lotus slow?", at: day.addingTimeInterval(11 * 3600 + 8 * 60))
        let backend = team.backend
        let at = day.addingTimeInterval(11 * 3600 + 20 * 60)
        team.change { link in
            link.log.append(SessionLinkMessage(
                id: "0000000000aa", kind: .message, from: backend, to: SessionLink.ownerID, text: "**Because** of the coarse levels.\n\n- 812 iterations", createdAt: at,
                state: .sent(at: at), audience: [SessionLink.ownerID]
            ))
        }
        let copied = HubConversationCopy.markdown(of: team.posts(of: line), in: team.link, format: format)
        #expect(copied == """
        **You** to Backend, Oct 9, 2026 at 11:08 AM
        Why is Lotus slow?

        **Backend** to you, Oct 9, 2026 at 11:20 AM
        **Because** of the coarse levels.

        - 812 iterations

        """)
        // No internal id anywhere.
        #expect(!copied.contains("0000000000aa"))
        // Several recipients are named together.
        var group = HubMockupTeam()
        group.post(from: group.ceo, to: [group.backend, group.frontend, group.tests], "Stand-up at ten.", at: day.addingTimeInterval(9 * 3600))
        let all = SessionLinkConversation(agents: [group.ceo, group.backend, group.frontend, group.tests])
        #expect(HubConversationCopy.markdown(of: group.posts(of: all), in: group.link, format: format).hasPrefix("**CEO** to Backend, Frontend, and Tests, Oct 9, 2026 at 9:00 AM\nStand-up at ten.\n"))
        // Nothing to copy: nothing.
        #expect(HubConversationCopy.markdown(of: [], in: team.link, format: format).isEmpty)
    }

}
