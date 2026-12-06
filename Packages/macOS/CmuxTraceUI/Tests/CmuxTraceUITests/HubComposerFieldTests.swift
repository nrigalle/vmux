import AppKit
import SwiftUI
import Testing
@testable import CmuxTraceUI

// Nested in the hub's keyboard tests so that every test that lays out a window runs one at a
// time: see there.
extension HubKeyboardTests {
/// The field the person writes in, laid out in a window and given the keyboard as the person
/// gives it: one line tall while empty with its prompt on the caret's line, growing with the
/// text up to six lines, then scrolling; Return sends, Shift-Return starts a line.
@MainActor
@Suite("Message field")
struct MessageField {
    /// What the field holds, outside the view, as the hub keeps it in the window's model.
    @MainActor
    @Observable
    final class Draft {
        var text = ""
        var sent = 0
        var wantsKeyboard = false
    }

    @MainActor
    private struct Scene {
        let lab: HubKeyboardLab
        let draft: Draft

        /// The field's text view, which has the keyboard.
        var field: HubMessageTextView? {
            lab.window.firstResponder as? HubMessageTextView
        }

        /// How tall the field's box is.
        var height: CGFloat {
            field?.enclosingScrollView?.frame.height ?? 0
        }
    }

    /// The composer at the foot of the hub, reading the draft in its body so that it follows it.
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
                    send: { draft.sent += 1 }
                )
            }
        }
    }

    private func scene(text: String = "") async -> Scene {
        let draft = Draft()
        draft.text = text
        let lab = HubKeyboardLab(size: CGSize(width: 420, height: 400), hubWidth: 420) { _ in
            Host(draft: draft)
        }
        await lab.settle(0.2)
        draft.wantsKeyboard = true
        await lab.settle(0.3)
        return Scene(lab: lab, draft: draft)
    }

    @Test func anEmptyFieldIsOneLineTallWithItsPromptOnTheCaretsLine() async throws {
        let scene = await scene()
        let field = try #require(scene.field)
        #expect(abs(scene.height - HubComposer.controlSize) < 0.5)
        let prompt = try #require(field.placeholderRect)
        // The prompt starts where the caret stands: same line, same left edge.
        #expect(abs(prompt.minY - field.caretLineRect.minY) < 0.5)
        #expect(abs(prompt.minX - field.caretLineRect.minX) < 0.5)
        #expect(field.placeholder == "Message Claude Lead")
    }

    @Test func theFieldGrowsWithItsTextUpToSixLinesThenScrolls() async throws {
        let scene = await scene()
        let one = scene.height
        scene.draft.text = "first\nsecond\nthird"
        await scene.lab.settle(0.2)
        let three = scene.height
        #expect(three > one + 2 * 14)
        scene.draft.text = (1...12).map { "line \($0)" }.joined(separator: "\n")
        await scene.lab.settle(0.2)
        let field = try #require(scene.field)
        let line = field.lineHeight
        #expect(abs(scene.height - (HubComposer.controlSize + 5 * line)) < 1)
        // Past six lines the text scrolls inside the field.
        #expect(field.frame.height > scene.height + line)
    }

    @Test func returnSendsAndShiftReturnStartsALine() async throws {
        let scene = await scene(text: "hello")
        let field = try #require(scene.field)
        field.setSelectedRange(NSRange(location: 5, length: 0))
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(scene.draft.sent == 1)
        #expect(scene.draft.text == "hello")
        field.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        await scene.lab.settle(0.05)
        #expect(scene.draft.text == "hello\n")
        #expect(scene.draft.sent == 1)
    }

    @Test func whatIsTypedLandsInTheDraft() async throws {
        let scene = await scene()
        await scene.lab.type("hi")
        #expect(scene.draft.text == "hi")
        #expect(scene.field?.placeholderRect == nil)
    }
}
}
