import AppKit
import CmuxTrace
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// Plan point 6 and R7: opening a long conversation shows its latest messages fast, also for
/// 2,000 posts, and nothing but a real change redraws its rows. The hub before this change built
/// and read every post of a 150-post page at each open and walked them all at each redraw: these
/// fail on it. Timing is a loose bound here; the 100 ms target is measured in a tagged Release
/// build with the `hub.open` signpost (`HubSignposts`).
@MainActor
@Suite("Hub speed")
struct HubSpeedTests {
    /// What a test changes while the conversation shows.
    @MainActor
    @Observable
    final class Holder {
        var team: HubMockupTeam
        var waits: [UUID: SessionLinkWait] = [:]

        init(team: HubMockupTeam) {
            self.team = team
        }
    }

    /// The CEO's line, drawn from what the holder holds now.
    private struct Line: View {
        let holder: Holder

        var body: some View {
            let team = holder.team
            let conversation = team.ceoLine
            HubConversationView(
                link: team.link, summary: team.summary(of: conversation), posts: team.posts(of: conversation), waits: holder.waits,
                attention: LinkAttentionArea(link: team.link, waits: holder.waits, storageError: nil, focusTerminal: { _ in }, update: { _ in }),
                sendError: nil, draft: .constant(""), back: {}, send: { _ in }, focusTerminal: { _ in }
            )
        }
    }

    /// A CEO line of 2,000 posts, the person and the CEO in turn, a third of them Markdown.
    private static func longLine() -> HubMockupTeam {
        var team = HubMockupTeam()
        let start = team.time(8, 0)
        for index in 0..<2_000 {
            let text = index % 3 == 0
                ? "**Step \(index).** Done:\n- the export\n- the `tests`"
                : "Message \(index) of a long day, long enough to wrap once in the narrow hub."
            let at = start.addingTimeInterval(Double(index) * 15)
            if index % 2 == 0 {
                team.post(from: nil, to: [team.ceo], text, at: at)
            } else {
                team.post(from: team.ceo, to: [SessionLink.ownerID], text, at: at)
            }
        }
        return team
    }

    /// Lays the line out in a window that is never shown, as the hub is.
    /// - Returns: The window, and how long the first layout took, in seconds.
    private func host(_ holder: Holder, probe: HubTranscriptProbe) -> (window: NSWindow, hosting: NSView, seconds: TimeInterval) {
        _ = NSApplication.shared
        let started = Date()
        let hosting = NSHostingView(rootView: Line(holder: holder).environment(\.hubTranscriptProbe, probe).frame(width: 420, height: 800))
        hosting.frame = CGRect(x: 0, y: 0, width: 420, height: 800)
        let window = NSWindow(contentRect: hosting.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        let seconds = Date().timeIntervalSince(started)
        settle(hosting)
        return (window, hosting, seconds)
    }

    /// Lets tasks and the next layouts happen.
    private func settle(_ hosting: NSView) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        hosting.layoutSubtreeIfNeeded()
    }

    @Test func openingA2000PostConversationBuildsAndReadsOnePage() throws {
        let holder = Holder(team: Self.longLine())
        #expect(holder.team.posts(of: holder.team.ceoLine).count == 2_000)
        let probe = HubTranscriptProbe()
        let shown = host(holder, probe: probe)
        defer { shown.window.close() }
        // One page of rows, each built and read at most a few times: never every post, nor the
        // 150 the hub drew before.
        #expect(probe.rows > 0)
        #expect(probe.rows < 100, "rows built: \(probe.rows)")
        #expect(probe.documents < 100, "messages read: \(probe.documents)")
        #expect(shown.seconds < 1.5, "first layout took \(shown.seconds) s")
    }

    @Test func aChangeOfAMembersStateRedrawsNoRow() throws {
        let holder = Holder(team: Self.longLine())
        let probe = HubTranscriptProbe()
        let shown = host(holder, probe: probe)
        defer { shown.window.close() }
        let built = probe.rows
        holder.waits = [holder.team.ceo: .asleep]
        settle(shown.hosting)
        #expect(probe.rows == built)
    }

    @Test func aNewMessageBuildsItsOwnRowNotThePage() throws {
        let holder = Holder(team: Self.longLine())
        let probe = HubTranscriptProbe()
        let shown = host(holder, probe: probe)
        defer { shown.window.close() }
        let built = probe.rows
        holder.team.post(from: holder.team.ceo, to: [SessionLink.ownerID], "One more.", at: holder.team.time(17, 0))
        settle(shown.hosting)
        // The new row, and at most the row whose place in its group it changed.
        #expect(probe.rows - built <= 6, "rows built for one message: \(probe.rows - built)")
    }
}
