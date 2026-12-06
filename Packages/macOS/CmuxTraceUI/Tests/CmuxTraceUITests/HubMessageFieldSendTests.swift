import AppKit
import CmuxTrace
import SwiftUI
import Testing
@testable import CmuxTraceUI

// Nested in the hub's keyboard tests so that every test that lays out a window runs one at a
// time.
extension HubKeyboardTests {
/// What the field shows after a send (Vmux v1, 6 Oct 17:53: the old SwiftUI field kept a
/// long sent message drawn, all selected in blue, with its prompt drawn over it). The real text
/// view is driven as the person and the input system drive it: about 600 characters over several
/// lines, then Return; selected first or not, with an accent typed through a dead key last. After
/// the send the field holds nothing and draws exactly what a field never typed in draws.
@MainActor
@Suite("Message field after a send")
struct MessageFieldAfterSend {
    /// What the field holds, outside the view, as the hub keeps it: a send takes the text and
    /// clears it, as the hub does once the team accepted the message.
    @MainActor
    @Observable
    final class Draft {
        var text = ""
        var sent: [String] = []
        var wantsKeyboard = false
    }

    /// The composer at the foot of the hub, reading the draft in its body.
    private struct Host: View {
        let draft: Draft

        var body: some View {
            VStack(spacing: 0) {
                Spacer()
                HubComposer(
                    audience: "Claude Lead",
                    draft: Binding(get: { draft.text }, set: { draft.text = $0 }),
                    refusal: nil,
                    takesKeyboard: draft.wantsKeyboard,
                    keyboardTaken: { draft.wantsKeyboard = false },
                    send: {
                        draft.sent.append(draft.text)
                        draft.text = ""
                    }
                )
            }
        }
    }

    /// His message of 17:53, a little over 600 characters on six lines.
    static let lines = [
        "Ce serait bien d'avoir une comprehension claire, precise et demontree de l'effet exact des niveaux aggressifs,",
        "pourquoi et pas 0 et 2, comment ca s'explique d'un point de vue mathematiques / matricielles et d'un point de vue",
        "physiques (parasitics du layout). C'est important d'avoir une maitrise parfaite de ca. Ca permettrait de savoir",
        "quand est-ce que l'utilisation de agressive levels peut casser. Est-ce claire? Il faut aussi penser aux differences",
        "entre les deux solveurs et a ce que chacun suppose des matrices, pour que la reponse tienne dans tous les cas utiles.",
        "Merci de me faire un point clair avant ce soir.",
    ]

    private func scene(_ scheme: ColorScheme) async throws -> (lab: HubKeyboardLab, draft: Draft, field: HubMessageTextView) {
        let draft = Draft()
        let lab = HubKeyboardLab(size: CGSize(width: 420, height: 400), hubWidth: 420) { _ in
            Host(draft: draft)
        }
        lab.window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        await lab.settle(0.2)
        draft.wantsKeyboard = true
        await lab.settle(0.3)
        let field = try #require(lab.window.firstResponder as? HubMessageTextView)
        return (lab, draft, field)
    }

    /// Types the message as the input system does: text, and Shift-Return between its lines.
    private func type(_ lines: [String], into field: HubMessageTextView, lab: HubKeyboardLab) async {
        for (index, line) in lines.enumerated() {
            field.insertText(line, replacementRange: NSRange(location: NSNotFound, length: 0))
            if index < lines.count - 1 {
                field.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
            }
        }
        await lab.settle(0.2)
    }

    /// Return, as the person presses it.
    private func send(_ field: HubMessageTextView, lab: HubKeyboardLab) async {
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await lab.settle(0.3)
    }

    /// The field's box as drawn, pixel by pixel.
    private func pixels(of field: HubMessageTextView) throws -> Data {
        let box = try #require(field.enclosingScrollView)
        let image = try #require(box.bitmapImageRepForCachingDisplay(in: box.bounds))
        box.cacheDisplay(in: box.bounds, to: image)
        return try #require(image.tiffRepresentation)
    }

    /// Writes the composer's area as `<name>.png` where renders are asked for.
    private func render(_ lab: HubKeyboardLab, _ name: String) throws {
        guard let directory = ViewRenderer.directory, let view = lab.window.contentView else { return }
        let area = CGRect(x: 0, y: 0, width: view.bounds.width, height: 120)
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: area))
        view.cacheDisplay(in: area, to: image)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try image.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
    }

    /// After a send: nothing in the field, no selection, one line tall, only the prompt drawn,
    /// pixel for pixel what the field drew before anything was typed.
    private func expectEmptyAfterSend(_ field: HubMessageTextView, empty: Data, sent: [String], expected: String) throws {
        #expect(sent == [expected])
        #expect(field.string.isEmpty)
        #expect(field.layoutManager?.numberOfGlyphs == 0)
        #expect(field.selectedRange() == NSRange(location: 0, length: 0))
        #expect(!field.hasMarkedText())
        #expect(field.placeholderRect != nil)
        #expect(abs((field.enclosingScrollView?.frame.height ?? 0) - HubComposer.controlSize) < 0.5)
        #expect(try pixels(of: field) == empty)
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func aLongMessageSentWhileAllSelectedLeavesOnlyThePrompt(scheme: ColorScheme) async throws {
        let (lab, draft, field) = try await scene(scheme)
        let empty = try pixels(of: field)
        await type(Self.lines, into: field, lab: lab)
        #expect(field.string.count >= 600)
        field.selectAll(nil)
        await lab.settle(0.1)
        try render(lab, "field-before-send-selected-\(scheme == .dark ? "dark" : "light")")
        await send(field, lab: lab)
        try render(lab, "field-after-send-selected-\(scheme == .dark ? "dark" : "light")")
        try expectEmptyAfterSend(field, empty: empty, sent: draft.sent, expected: Self.lines.joined(separator: "\n"))
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func aLongMessageSentWithTheCaretAtItsEndLeavesOnlyThePrompt(scheme: ColorScheme) async throws {
        let (lab, draft, field) = try await scene(scheme)
        let empty = try pixels(of: field)
        await type(Self.lines, into: field, lab: lab)
        await send(field, lab: lab)
        try render(lab, "field-after-send-caret-\(scheme == .dark ? "dark" : "light")")
        try expectEmptyAfterSend(field, empty: empty, sent: draft.sent, expected: Self.lines.joined(separator: "\n"))
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func aMessageEndingInAnAccentTypedThroughADeadKeyLeavesOnlyThePrompt(scheme: ColorScheme) async throws {
        let (lab, draft, field) = try await scene(scheme)
        let empty = try pixels(of: field)
        await type(Self.lines, into: field, lab: lab)
        // Option-E, then E: the dead key opens a composition, the letter closes it with "é".
        field.insertText(" C'est demontr", replacementRange: NSRange(location: NSNotFound, length: 0))
        field.setMarkedText("\u{00B4}", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(field.hasMarkedText())
        field.insertText("\u{00E9}", replacementRange: NSRange(location: NSNotFound, length: 0))
        await lab.settle(0.1)
        #expect(!field.hasMarkedText())
        try render(lab, "field-before-send-accent-\(scheme == .dark ? "dark" : "light")")
        await send(field, lab: lab)
        try render(lab, "field-after-send-accent-\(scheme == .dark ? "dark" : "light")")
        try expectEmptyAfterSend(field, empty: empty, sent: draft.sent, expected: Self.lines.joined(separator: "\n") + " C'est demontr\u{00E9}")
    }

    @Test func returnWhileTheDeadKeyIsOpenFinishesTheAccentAndSendsNothing() async throws {
        let (lab, draft, field) = try await scene(.light)
        await type(["Une ligne"], into: field, lab: lab)
        field.setMarkedText("\u{00B4}", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        await send(field, lab: lab)
        #expect(draft.sent.isEmpty)
    }

    /// The sent bubble: the whole message, however long, and no "Read full message".
    @Test func theSentBubbleShowsTheWholeMessage() throws {
        let lead = UUID()
        var link = SessionLink(workspaceID: UUID(), members: [
            SessionLinkMember(panelID: lead, sessionID: nil, provider: .claude, name: "Claude Lead", role: ""),
        ], brief: "", createdAt: Date())
        _ = try link.sendFromOwner(to: [lead], text: Self.lines.joined(separator: "\n"), now: Date(), makeID: SessionLink.randomReference)
        _ = try link.sendFromOwner(to: [lead], text: "Short.", now: Date(), makeID: SessionLink.randomReference)
        let posts = link.posts.map(\.post)
        /// The bubble's height at 300 points wide, as SwiftUI lays it out.
        func height(_ post: SessionLinkPost) -> CGFloat {
            let host = NSHostingController(rootView: HubBubble(post: post, isOwner: true).frame(width: 300).fixedSize(horizontal: false, vertical: true))
            return host.sizeThatFits(in: CGSize(width: 300, height: 10_000)).height
        }
        // Some twenty lines at 18.2 points each, where the one-line bubble is about 34 points:
        // the whole message, nothing folded.
        #expect(height(posts[0]) > height(posts[1]) + 15 * HubThreadMetrics.textLine)
        for scheme in [ColorScheme.light, .dark] {
            try ViewRenderer.write(
                HubBubble(post: posts[0], isOwner: true).frame(width: 300).padding(12).background(Color.traceSurface),
                named: "field-sent-bubble-\(scheme == .dark ? "dark" : "light")", size: CGSize(width: 324, height: 460), scheme: scheme
            )
        }
    }
}
}
