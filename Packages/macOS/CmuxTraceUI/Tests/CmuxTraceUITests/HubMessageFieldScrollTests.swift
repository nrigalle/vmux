import AppKit
import CmuxTrace
import SwiftUI
import Testing
@testable import CmuxTraceUI

extension HubKeyboardTests {
/// A long message stays in sight while it is typed (7 Oct 11:22: the field, at its
/// most lines, kept jumping back to its first line and hid the line being typed). The real text
/// view is driven as the input system drives it, past its most lines, in the middle and with a
/// long block at once; after each keystroke and each SwiftUI update the caret's line is in sight
/// and the field never goes back to its top.
@MainActor
@Suite("Message field while typing a long message")
struct MessageFieldWhileTyping {
    /// What the field holds, outside the view, as the hub keeps it; `tick` makes the composer
    /// draw again for no other reason.
    @MainActor
    @Observable
    final class Draft {
        var text = ""
        var wantsKeyboard = false
        var tick = 0
    }

    /// The composer at the foot of the hub, reading the draft in its body.
    private struct Host: View {
        let draft: Draft

        var body: some View {
            VStack(spacing: 0) {
                Spacer()
                Text("\(draft.tick)").opacity(0)
                HubComposer(
                    audience: "CEO",
                    draft: Binding(get: { draft.text }, set: { draft.text = $0 }),
                    refusal: nil,
                    takesKeyboard: draft.wantsKeyboard,
                    keyboardTaken: { draft.wantsKeyboard = false },
                    send: {}
                )
            }
        }
    }

    private func scene() async throws -> (lab: HubKeyboardLab, draft: Draft, field: HubMessageTextView) {
        let draft = Draft()
        let lab = HubKeyboardLab(size: CGSize(width: 420, height: 500), hubWidth: 420) { _ in
            Host(draft: draft)
        }
        await lab.settle(0.2)
        draft.wantsKeyboard = true
        await lab.settle(0.3)
        let field = try #require(lab.window.firstResponder as? HubMessageTextView)
        return (lab, draft, field)
    }

    /// The caret's line, in the text view's coordinates.
    private func caretLine(_ field: HubMessageTextView) -> CGRect {
        guard let layoutManager = field.layoutManager, let container = field.textContainer else { return .zero }
        layoutManager.ensureLayout(for: container)
        let location = field.selectedRange().location
        let text = field.string as NSString
        var line: CGRect
        if location >= text.length, !layoutManager.extraLineFragmentRect.isEmpty {
            line = layoutManager.extraLineFragmentRect
        } else {
            let glyph = layoutManager.glyphIndexForCharacter(at: min(location, max(0, text.length - 1)))
            line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        return line.offsetBy(dx: field.textContainerOrigin.x, dy: field.textContainerOrigin.y)
    }

    /// Whether the caret's line shows whole in the field.
    private func caretInSight(_ field: HubMessageTextView) -> Bool {
        let visible = field.visibleRect
        let line = caretLine(field)
        return line.minY >= visible.minY - 0.5 && line.maxY <= visible.maxY + 0.5
    }

    /// How far the field is scrolled down, in points.
    private func scrolled(_ field: HubMessageTextView) -> CGFloat {
        field.enclosingScrollView?.contentView.bounds.origin.y ?? 0
    }

    @Test func theLineBeingTypedStaysInSightPastTheMostLines() async throws {
        let (lab, draft, field) = try await scene()
        var failures: [String] = []
        // Twenty lines, a word at a time, with SwiftUI drawing between keystrokes.
        for line in 0..<20 {
            for word in "line \(line) of a message long enough to need the field to scroll".split(separator: " ") {
                field.insertText(String(word) + " ", replacementRange: NSRange(location: NSNotFound, length: 0))
                await lab.settle(0.01)
                if !caretInSight(field) { failures.append("typing line \(line)") }
            }
            field.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
            await lab.settle(0.01)
            if !caretInSight(field) { failures.append("new line after \(line)") }
            // An update of the hub that has nothing to do with the field.
            draft.tick += 1
            await lab.settle(0.02)
            if !caretInSight(field) { failures.append("update after line \(line)") }
        }
        #expect(failures.isEmpty, "caret out of sight: \(failures.prefix(5))")
        #expect(scrolled(field) > 0)
        #expect(draft.text.hasPrefix("line 0 of"))

        // In the middle: the caret's line comes into sight and stays there.
        let middle = (field.string as NSString).range(of: "line 9 of").location
        field.setSelectedRange(NSRange(location: middle, length: 0))
        field.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        await lab.settle(0.05)
        #expect(caretInSight(field))
        draft.tick += 1
        await lab.settle(0.05)
        #expect(caretInSight(field))

        // A long block at once, at the end.
        field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0))
        let block = (0..<15).map { "Pasted line \($0) that is long enough to wrap in a narrow field." }.joined(separator: "\n")
        field.insertText(block, replacementRange: NSRange(location: NSNotFound, length: 0))
        await lab.settle(0.05)
        #expect(caretInSight(field))
        draft.tick += 1
        await lab.settle(0.05)
        #expect(caretInSight(field))
        #expect(scrolled(field) > 0)
    }

    /// Types `count` long lines, a word at a time.
    private func typeLines(_ count: Int, into field: HubMessageTextView, lab: HubKeyboardLab) async {
        for line in 0..<count {
            field.insertText("line \(line) of a message long enough to need the field to scroll", replacementRange: NSRange(location: NSNotFound, length: 0))
            field.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
            await lab.settle(0.01)
        }
    }

    /// Whether a character's line shows whole in the field.
    private func inSight(_ location: Int, in field: HubMessageTextView) -> Bool {
        guard let layoutManager = field.layoutManager else { return false }
        let glyph = layoutManager.glyphIndexForCharacter(at: min(location, max(0, (field.string as NSString).length - 1)))
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).offsetBy(dx: 0, dy: field.textContainerOrigin.y)
        let visible = field.visibleRect
        return line.minY >= visible.minY - 0.5 && line.maxY <= visible.maxY + 0.5
    }

    /// Turn 47: when he scrolls up to reread, an update that has nothing to do with the field
    /// leaves him there; his next keystroke brings the caret back.
    @Test func aDraftScrolledUpToRereadStaysWhereHeScrolled() async throws {
        let (lab, draft, field) = try await scene()
        await typeLines(20, into: field, lab: lab)
        #expect(scrolled(field) > 0)
        // He scrolls up, as a trackpad or the scroller does: a live scroll to the top.
        let scroll = try #require(field.enclosingScrollView)
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        await lab.settle(0.1)
        let reading = scrolled(field)
        #expect(!caretInSight(field))
        draft.tick += 1
        await lab.settle(0.1)
        #expect(scrolled(field) == reading)
        // A keystroke follows the caret again.
        field.insertText("y", replacementRange: NSRange(location: NSNotFound, length: 0))
        await lab.settle(0.05)
        #expect(caretInSight(field))
    }

    /// Turn 47: a selection made upward follows its moving end, the upper one.
    @Test func aBackwardSelectionFollowsItsMovingEnd() async throws {
        let (lab, draft, field) = try await scene()
        await typeLines(20, into: field, lab: lab)
        for _ in 0..<12 {
            field.doCommand(by: #selector(NSResponder.moveUpAndModifySelection(_:)))
        }
        await lab.settle(0.05)
        draft.tick += 1
        await lab.settle(0.05)
        #expect(field.selectedRange().length > 0)
        #expect(inSight(field.selectedRange().location, in: field))
    }

    /// Undo and a paste from the real clipboard keep the caret's line in sight.
    @Test func undoAndAClipboardPasteKeepTheCaretInSight() async throws {
        let (lab, _, field) = try await scene()
        await typeLines(12, into: field, lab: lab)
        let pasteboard = NSPasteboard.general
        let kept = pasteboard.string(forType: .string)
        defer {
            pasteboard.clearContents()
            if let kept { pasteboard.setString(kept, forType: .string) }
        }
        pasteboard.clearContents()
        pasteboard.setString((0..<15).map { "Pasted line \($0) long enough to wrap in the field." }.joined(separator: "\n"), forType: .string)
        field.paste(nil)
        await lab.settle(0.1)
        #expect(caretInSight(field))
        field.undoManager?.undo()
        await lab.settle(0.1)
        #expect(caretInSight(field))
    }
}
}
