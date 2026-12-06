import AppKit
import CmuxTrace
import SwiftUI
import Testing
@testable import CmuxTraceUI

extension HubKeyboardTests {
@MainActor
@Suite("Message field never goes blank")
struct MessageFieldNeverBlank {
    @MainActor
    @Observable
    final class Draft {
        var text = ""
        var wantsKeyboard = false
        var tick = 0
        var width: CGFloat = 420
    }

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
            .frame(width: draft.width)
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

    /// What is wrong with the field as it stands, nil when its text shows.
    private func fault(_ field: HubMessageTextView) -> String? {
        guard let layoutManager = field.layoutManager, let container = field.textContainer, let clip = field.enclosingScrollView?.contentView else { return "no layout" }
        guard !field.string.isEmpty else { return nil }
        let expected = field.bounds.width - 2 * field.textContainerInset.width
        if abs(container.size.width - expected) > 1 { return "container width \(container.size.width), view wants \(expected)" }
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container).offsetBy(dx: field.textContainerOrigin.x, dy: field.textContainerOrigin.y)
        let visible = field.visibleRect
        if !used.intersects(visible) { return "text at \(used), visible \(visible)" }
        if clip.bounds.minY > max(0, field.frame.height - clip.bounds.height) + 1 { return "scrolled to \(clip.bounds.minY) past a document \(field.frame.height) tall" }
        if field.frame.height > used.maxY + clip.bounds.height { return "document \(field.frame.height) tall for text ending at \(used.maxY)" }
        return nil
    }

    /// 9 Oct report: the text vanished while typing, the field six lines tall and
    /// blank. SwiftUI measures the field at widths 0 and infinity on every layout (the row's
    /// flexibility probes). Measured at 0, the live text was laid out one letter a line: its
    /// view grew to thousands of points and the field scrolled there, far past the text, until
    /// something laid it out again. A measure must leave the text and the scroll as they are.
    @Test func measuringAtAProbeWidthLeavesTheTextWhereItIs() async throws {
        let (lab, _, field) = try await scene()
        for line in 0..<12 {
            field.insertText("line \(line) of a message long enough to need the field to scroll", replacementRange: NSRange(location: NSNotFound, length: 0))
            field.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
            await lab.settle(0.01)
        }
        await lab.settle(0.1)
        let scroll = try #require(field.enclosingScrollView)
        let document = field.frame.height
        let scrolled = scroll.contentView.bounds.minY
        let height = field.height(proposedWidth: field.bounds.width, maxLines: 6)
        try #require(scrolled > 0)
        for probe in [CGFloat(0), .infinity, 1, 24, -5, .nan] {
            let measured = field.height(proposedWidth: probe, maxLines: 6)
            // Read before anything lays the text out again, as a draw would find it.
            #expect(field.frame.height == document, "document after a measure at \(probe)")
            #expect(scroll.contentView.bounds.minY == scrolled, "scroll after a measure at \(probe)")
            #expect(measured == height, "height answered at \(probe)")
        }
        #expect(fault(field) == nil)
        // At its real width the answer is the same six lines, and nothing moved.
        #expect(field.height(proposedWidth: field.bounds.width, maxLines: 6) == height)
        #expect(scroll.contentView.bounds.minY == scrolled)
    }

    /// The field through its life: typed past its most lines, the hub redrawn and resized,
    /// most of the text deleted, a long paste, everything replaced, grown again. Its text shows
    /// after each.
    @Test func theTextShowsThroughTypingPastingAndResizing() async throws {
        let (lab, draft, field) = try await scene()
        var faults: [String] = []
        func check(_ what: String) { if let fault = fault(field) { faults.append("\(what): \(fault)") } }
        for line in 0..<12 {
            for word in "line \(line) of a message long enough to need the field to scroll".split(separator: " ") {
                field.insertText(String(word) + " ", replacementRange: NSRange(location: NSNotFound, length: 0))
                await lab.settle(0.01)
                check("typing line \(line)")
            }
            field.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
            draft.tick += 1
            await lab.settle(0.02)
            check("tick after line \(line)")
        }
        // The hub's width changes (sidebar divider), back and forth.
        for width in [CGFloat(360), 300, 420, 380, 420] {
            draft.width = width
            await lab.settle(0.05)
            check("width \(width)")
        }
        // Shrink: delete most of it, then type again.
        field.setSelectedRange(NSRange(location: 20, length: (field.string as NSString).length - 20))
        field.insertText("", replacementRange: field.selectedRange())
        await lab.settle(0.05)
        check("after deleting")
        field.insertText(" more words typed after the delete", replacementRange: NSRange(location: NSNotFound, length: 0))
        await lab.settle(0.05)
        check("typing after delete")
        // Paste a long block, tick, shrink to one char, grow again.
        let block = (0..<40).map { "Pasted line \($0) that is long enough to wrap in a narrow field." }.joined(separator: "\n")
        field.insertText(block, replacementRange: NSRange(location: NSNotFound, length: 0))
        await lab.settle(0.05)
        check("paste")
        draft.tick += 1
        await lab.settle(0.05)
        check("tick after paste")
        field.selectAll(nil)
        field.insertText("a", replacementRange: field.selectedRange())
        await lab.settle(0.05)
        check("replace all by a")
        for i in 0..<8 {
            field.insertText("word \(i) and more words to wrap the line around the field ", replacementRange: NSRange(location: NSNotFound, length: 0))
            await lab.settle(0.01)
            check("regrow \(i)")
        }
        #expect(faults.isEmpty, "\(faults.prefix(12))")
    }
}
}
