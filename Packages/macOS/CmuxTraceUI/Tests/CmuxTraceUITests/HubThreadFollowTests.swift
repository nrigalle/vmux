import AppKit
import CmuxTrace
import SwiftUI
import Testing
@testable import CmuxTraceUI

// Nested in the hub's keyboard tests so that every test that lays out a window runs one at a
// time: see there.
extension HubKeyboardTests {
/// A thread that shows its latest message keeps showing it when the room above it changes: the
/// area under the header appears ("A message sits in Bravo's prompt") and takes its height
/// from the thread. Read from a window laid out as the app's is, never shown.
@MainActor
@Suite("Thread follows its end")
struct ThreadFollowsItsEnd {
    /// A hub on a conversation long enough to scroll, opened on its latest message.
    @MainActor
    private struct Scene {
        let test: HubTestWindow
        let team: SessionLink
        let lab: HubKeyboardLab

        /// The thread's scroll view: the tallest content the hub scrolls.
        var thread: NSScrollView? {
            var found: [NSScrollView] = []
            func walk(_ view: NSView) {
                if let scroll = view as? NSScrollView { found.append(scroll) }
                view.subviews.forEach(walk)
            }
            lab.window.contentView.map(walk)
            return found.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
        }

        /// How far the foot of the thread is under the fold, in points: 0 when its latest
        /// message shows.
        var hiddenAtTheEnd: CGFloat {
            guard let thread, let document = thread.documentView else { return .infinity }
            let visible = thread.documentVisibleRect
            return document.isFlipped ? document.bounds.maxY - visible.maxY : visible.minY - document.bounds.minY
        }

        /// How tall the room of the thread is.
        var viewportHeight: CGFloat {
            thread?.contentView.bounds.height ?? 0
        }
    }

    private func scene(messages: Int = 40) async throws -> Scene {
        let test = try HubTestWindow()
        let team = try test.link(["Alpha", "Bravo"])
        let agents = team.members.map(\.panelID)
        for number in 1...messages {
            _ = try test.model.links.sendFromOwner(in: team.id, to: agents, text: "Message \(number) of the conversation, long enough to fill a line of the thread.")
        }
        let model = test.model
        model.hubConversations[team.id] = SessionLinkConversation(agents: Set(agents))
        let lab = HubKeyboardLab(hubWidth: CGFloat(model.linkPanelWidth)) { _ in
            Color.clear.overlay(alignment: .trailing) {
                StartupHub(model: model, linkID: team.id, navigation: HubNavigation(), focusTerminal: { _ in })
            }
        }
        await lab.settle(0.3)
        return Scene(test: test, team: team, lab: lab)
    }

    @Test func aLongThreadOpensOnItsLatestMessage() async throws {
        let scene = try await scene()
        #expect(scene.thread != nil)
        #expect((scene.thread?.documentView?.frame.height ?? 0) > scene.viewportHeight)
        #expect(scene.hiddenAtTheEnd < 1)
    }

    @Test func theThreadStillShowsItsLatestMessageWhenTheAreaUnderTheHeaderAppears() async throws {
        let scene = try await scene()
        let before = scene.viewportHeight
        try #require(scene.hiddenAtTheEnd < 1)

        // Bravo's prompt holds a message nobody submitted: the area appears above the thread.
        scene.test.model.links.update(scene.team.id) { $0.pause(.byPerson) }
        await scene.lab.settle(0.3)

        #expect(scene.viewportHeight < before - 20)
        #expect(scene.hiddenAtTheEnd < 1)
    }

    @Test func theThreadStillShowsItsLatestMessageWhenThatAreaGoesAway() async throws {
        let scene = try await scene()
        scene.test.model.links.update(scene.team.id) { $0.pause(.byPerson) }
        await scene.lab.settle(0.3)
        let small = scene.viewportHeight

        scene.test.model.links.update(scene.team.id) { $0.resume() }
        await scene.lab.settle(0.3)
        #expect(scene.viewportHeight > small + 20)
        #expect(scene.hiddenAtTheEnd < 1)
    }

    @Test func aThreadThePersonScrolledUpStaysWhereTheyRead() async throws {
        let scene = try await scene()
        let thread = try #require(scene.thread)
        let document = try #require(thread.documentView)
        // Up by 300 points, as a scroll would.
        let visible = thread.documentVisibleRect
        let origin = document.isFlipped ? CGPoint(x: 0, y: visible.minY - 300) : CGPoint(x: 0, y: visible.minY + 300)
        thread.contentView.scroll(to: origin)
        thread.reflectScrolledClipView(thread.contentView)
        await scene.lab.settle(0.2)
        let away = scene.hiddenAtTheEnd
        try #require(away > 250)

        scene.test.model.links.update(scene.team.id) { $0.pause(.byPerson) }
        await scene.lab.settle(0.3)
        // Not pulled to the end: what the person was reading is still there.
        #expect(scene.hiddenAtTheEnd > 250)
    }

    /// Scrolls the thread up by `points`, as his scroll would.
    private func scrollUp(_ scene: Scene, by points: CGFloat) async throws {
        let thread = try #require(scene.thread)
        let document = try #require(thread.documentView)
        let visible = thread.documentVisibleRect
        let origin = document.isFlipped ? CGPoint(x: 0, y: max(0, visible.minY - points)) : CGPoint(x: 0, y: visible.minY + points)
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: thread)
        thread.contentView.scroll(to: origin)
        thread.reflectScrolledClipView(thread.contentView)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: thread)
        await scene.lab.settle(0.2)
    }

    /// The hub's message field.
    private func field(_ scene: Scene) throws -> HubMessageTextView {
        var found: HubMessageTextView?
        func walk(_ view: NSView) {
            if let field = view as? HubMessageTextView { found = field }
            view.subviews.forEach(walk)
        }
        scene.lab.window.contentView.map(walk)
        return try #require(found)
    }

    /// A member writes to him.
    private func reply(_ scene: Scene, _ text: String) {
        let alpha = scene.team.members[0].panelID
        scene.test.model.links.update(scene.team.id) { link in
            link.log.append(SessionLinkMessage(
                id: UUID().uuidString, kind: .message, from: alpha, to: SessionLink.ownerID, text: text, createdAt: Date(), state: .sent(at: Date()),
                audience: [SessionLink.ownerID]
            ))
        }
    }

    /// His 17:21 bug: he sends a long draft (the field shrinks back) after scrolling up, and the
    /// thread shows what he sent.
    @Test func sendingAlwaysShowsTheEndEvenAfterScrollingUp() async throws {
        let scene = try await scene()
        try await scrollUp(scene, by: 900)
        try #require(scene.hiddenAtTheEnd > 800)
        let field = try field(scene)
        let draft = (1...8).map { "Line \($0) of a long answer to the team." }.joined(separator: "\n")
        field.insertText(draft, replacementRange: NSRange(location: NSNotFound, length: 0))
        await scene.lab.settle(0.2)
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await scene.lab.settle(0.4)
        #expect(scene.test.model.links.link(scene.team.id)?.log.last?.text.hasPrefix("Line 1") == true)
        #expect(scene.hiddenAtTheEnd < 1)
    }

    /// His rule of 17:22: at the bottom, a reply keeps him at the bottom; scrolled up himself,
    /// even a little, a reply never moves him.
    @Test func aReplyIsFollowedOnlyFromTheBottom() async throws {
        let scene = try await scene()
        reply(scene, "Done: the export passes.")
        await scene.lab.settle(0.4)
        #expect(scene.hiddenAtTheEnd < 1)
        try await scrollUp(scene, by: 120)
        let away = scene.hiddenAtTheEnd
        try #require(away > 100)
        reply(scene, "And the Letter size passes too.")
        await scene.lab.settle(0.4)
        #expect(scene.hiddenAtTheEnd > 100)
    }

    /// Scrolled up far, a reply leaves him where he reads.
    @Test func aReplyLeavesHimWhereHeReadsFarUp() async throws {
        let scene = try await scene()
        try await scrollUp(scene, by: scene.viewportHeight * 2)
        let away = scene.hiddenAtTheEnd
        try #require(away > scene.viewportHeight * 1.5)
        reply(scene, "Done: the export passes.")
        await scene.lab.settle(0.4)
        #expect(scene.hiddenAtTheEnd > scene.viewportHeight)
    }

}
}
