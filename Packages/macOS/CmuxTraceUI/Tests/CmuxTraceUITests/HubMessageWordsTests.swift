import AppKit
import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// How a message's words are set in its bubble: whole, as written, with code between backticks
/// in a monospaced face, and the time where it never touches the words.
@MainActor
struct HubMessageWordsTests {
    private func shape(_ text: String) -> [String] {
        HubMessageWords.segments(of: text).map { $0.isCode ? "[\($0.text)]" : $0.text }
    }

    @Test func codeBetweenBackticksIsSetApartAndTheBackticksAreLeftOut() {
        #expect(shape("Saved in `runs/2026-10-06/` today") == ["Saved in ", "[runs/2026-10-06/]", " today"])
        #expect(shape("`a` and `b`") == ["[a]", " and ", "[b]"])
    }

    @Test func aFencedBlockIsSetApartAndItsFencesAreLeftOut() {
        let text = "To reproduce:\n```\npython tools/replay.py sys_03.npz --precond amg\n```\nNext: report."
        #expect(shape(text) == ["To reproduce:\n", "[python tools/replay.py sys_03.npz --precond amg]", "\nNext: report."])
        // A language named after the fence is no part of the code.
        #expect(shape("```swift\nlet a = 1\nlet b = 2\n```") == ["[let a = 1\nlet b = 2]"])
    }

    @Test func whatIsNotPairedStaysAsWritten() {
        #expect(shape("It's a ` lone backtick") == ["It's a ` lone backtick"])
        #expect(shape("```\nno closing fence") == ["```\nno closing fence"])
        // A span never runs over a line break.
        #expect(shape("one `half\nother` half") == ["one `half\nother` half"])
        #expect(shape("empty `` pair") == ["empty `` pair"])
    }

    @Test func everythingElseIsKeptAsWrittenWithoutAnyMarkup() {
        let text = "Globs *.swift and *.md, snake_case_name, C:\\path\\to, **not bold**, [no](link)\n\n- a list\n1. kept"
        #expect(shape(text) == [text])
    }

    @Test func aLongMessageIsShownWholeNeverCut() {
        let text = (1...40).map { "Line \($0) of a long plan, written in full by the person." }.joined(separator: "\n")
        let post = HubMessageWordsTests.post(text)
        let bubble = NSHostingView(rootView: HubBubble(post: post, isOwner: true).frame(width: 300))
        let height = bubble.fittingSize.height
        // Forty lines of 13 pt text, each in its line box: nothing is held back for later.
        #expect(height > 40 * HubThreadMetrics.textLine)
    }

    @Test func aShortMessageKeepsItsTimeOnItsOneLine() {
        let withTime = NSHostingView(rootView: HubBubble(post: HubMessageWordsTests.post("Ok"), isOwner: false, showsTime: true).frame(width: 300)).fittingSize
        let withoutTime = NSHostingView(rootView: HubBubble(post: HubMessageWordsTests.post("Ok"), isOwner: false, showsTime: false).frame(width: 300)).fittingSize
        #expect(abs(withTime.height - withoutTime.height) < 0.5)
    }

    /// A post of the person, for a bubble.
    static func post(_ text: String) -> SessionLinkPost {
        var team = HubMockupTeam()
        team.post(from: nil, to: [team.backend], text, at: team.time(11, 8))
        return team.posts(of: SessionLinkConversation(agents: [team.backend]))[0]
    }
}
