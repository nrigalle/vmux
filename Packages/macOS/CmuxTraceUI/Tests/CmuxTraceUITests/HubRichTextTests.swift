import AppKit
import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

// Item 57 (9 Oct): messages drawn with Markdown, tables as real grids, code and
// drawings in a fixed face without wrapping, LaTeX as formulas, at the whole width of the hub.

@MainActor
struct HubRichTextTests {
    /// The plain characters of a line of pieces: code in brackets, formulas in braces.
    private func plain(_ inlines: [HubRichInline]) -> String {
        inlines.map { inline in
            switch inline {
            case let .text(words): String(words.characters)
            case let .code(code): "[\(code)]"
            case let .math(latex, _): "{\(latex)}"
            }
        }.joined()
    }

    private func blocks(_ text: String) -> [HubRichBlock] {
        HubRichText.parse(text).blocks
    }

    // MARK: Plain stays plain

    @Test func aMessageOfWordsAndInlineCodeIsDrawnAsBefore() {
        for text in [
            "Tests pass.", "Run `swift test` in Packages/macOS.\n\nThen tell me.", "a*b and c*d, snake_case_name, *.swift and *.md",
            "It costs $5 and then $10.", "2 < 3 | 4", "unclosed `tick and a ``` fence never closed\nstill words", "Pipes | without | a delimiter row",
        ] {
            #expect(HubRichText.parse(text).isPlain, "\(text)")
        }
        for text in ["**Done**", "# Title", "- one\n- two", "> quoted", "```\ncode\n```", "$x^2$", "| a | b |\n|---|---|\n| 1 | 2 |", "see [docs](https://example.com)"] {
            #expect(!HubRichText.parse(text).isPlain, "\(text)")
        }
    }

    // MARK: Markdown

    @Test func markdownBlocksAreRead() {
        let read = blocks("# Plan\n\nWe ship **today**, *not* later.\n\n- first\n  - nested `x`\n2) second\n\n> a quote\n> on two lines\n\n---\nend")
        guard read.count == 8 else {
            Issue.record("\(read)")
            return
        }
        guard case let .heading(1, title) = read[0], case let .paragraph(words) = read[1], case let .item("•", 0, first) = read[2],
              case let .item("•", 1, nested) = read[3], case let .item("2.", 0, second) = read[4], case let .quote(quote) = read[5],
              case .rule = read[6], case let .paragraph(end) = read[7] else {
            Issue.record("\(read)")
            return
        }
        #expect(plain(title) == "Plan")
        #expect(plain(words) == "We ship today, not later.")
        #expect(plain(first) == "first" && plain(nested) == "nested [x]" && plain(second) == "second")
        #expect(plain(quote) == "a quote\non two lines")
        #expect(plain(end) == "end")
        // Bold and italic are kept as intents, for the text to draw.
        guard case let .text(styled) = words[0] else { return }
        #expect(styled.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
        #expect(styled.runs.contains { $0.inlinePresentationIntent == .emphasized })
    }

    // MARK: Tables

    @Test func aPipeTableIsAGrid() {
        let read = blocks("Results:\n\n| Layout | Iterations | Note |\n|:-------|-----------:|:----:|\n| Lotus | 812 | slow \\| stuck |\n| Ref `A` | 19 |\n\nAfter.")
        guard read.count == 3, case let .table(table) = read[1] else {
            Issue.record("\(read)")
            return
        }
        #expect(table.header.map(plain) == ["Layout", "Iterations", "Note"])
        #expect(table.alignments == [.leading, .trailing, .center])
        // An escaped bar stays in its cell; a short row is filled.
        #expect(table.rows.map { $0.map(plain) } == [["Lotus", "812", "slow | stuck"], ["Ref [A]", "19", ""]])
    }

    @Test func aBrokenTableStaysWords() {
        // No delimiter row, or one with another number of cells: words, as written.
        for text in ["| a | b |\n| 1 | 2 |", "| a | b |\n|---|\n| 1 | 2 |", "| a | b |\n|---|:x:|\n| 1 | 2 |"] {
            let read = blocks(text)
            #expect(read.count == 1)
            guard case let .paragraph(words) = read.first else {
                Issue.record("\(read)")
                continue
            }
            #expect(plain(words) == text)
        }
    }

    // MARK: Code and drawings

    @Test func fencedCodeAndDrawingsKeepTheirLines() {
        let fence = blocks("Before\n```swift\nlet a = 1\n  let b = 2 | 3\n```\nAfter")
        #expect(fence == [.paragraph(HubRichText.inlines(of: "Before")), .code("let a = 1\n  let b = 2 | 3"), .paragraph(HubRichText.inlines(of: "After"))])
        let box = "┌────┐\n│ CEO│\n└─┬──┘\n  │"
        #expect(blocks("Org:\n" + box + "\nDone.") == [.paragraph(HubRichText.inlines(of: "Org:")), .code(box), .paragraph(HubRichText.inlines(of: "Done."))])
        let frame = "+-----+-----+\n| a   | b   |\n+-----+-----+"
        #expect(blocks(frame) == [.code(frame)])
        // A fence never closed takes nothing with it.
        #expect(HubRichText.parse("```\nnever closed").isPlain)
    }

    // MARK: Math

    @Test func formulasAreReadInAndOutOfLines() {
        let read = blocks("Energy is $E = mc^2$ and \\(a^2+b^2\\).\n\n$$\n\\int_0^1 x^2 \\, dx = \\frac{1}{3}\n$$\n\n\\[ \\sum_{i=1}^n i \\]")
        guard read.count == 3, case let .paragraph(line) = read[0] else {
            Issue.record("\(read)")
            return
        }
        #expect(plain(line) == "Energy is {E = mc^2} and {a^2+b^2}.")
        #expect(read[1] == .math(latex: "\\int_0^1 x^2 \\, dx = \\frac{1}{3}", source: "$$\n\\int_0^1 x^2 \\, dx = \\frac{1}{3}\n$$"))
        #expect(read[2] == .math(latex: "\\sum_{i=1}^n i", source: "\\[ \\sum_{i=1}^n i \\]"))
        // Money is no formula; an opening never closed is words.
        #expect(plain(HubRichText.inlines(of: "From $5 to $10, or $5-$10, or \\$x$.")) == "From $5 to $10, or $5-$10, or $x$.")
        #expect(HubRichText.parse("$$\nnever closed\n\nnext").isPlain)
    }

    @Test func formulasAreDrawnAndBadLaTeXFallsBackToItsSource() {
        let good = HubMath.formula("\\frac{1}{3}", size: 13, isDisplay: true)
        #expect((good?.image.size.width ?? 0) > 0 && (good?.image.size.height ?? 0) > 0)
        #expect(good?.image.isTemplate == true)
        #expect(HubMath.formula("\\frac{1}{", size: 13, isDisplay: false) == nil)
        #expect(HubMath.formula("\\notacommand{x}", size: 13, isDisplay: false) == nil)
        // The bubble still has something to show: never an empty one.
        let size = NSHostingView(rootView: HubMessageBody(text: "Bad: $\\frac{1}{$ here.\n\n$$\n\\notacommand{x}\n$$", isOwner: false, time: "11:08").frame(width: 300)).fittingSize
        #expect(size.height > 30)
    }

    // MARK: Mixed, and read once

    @Test func aMixedMessageKeepsItsOrderAndIsReadOnce() {
        let text = "## Step 1\nThe solver needs $n$ iterations:\n\n| Layout | n |\n|---|---|\n| Lotus | 812 |\n\n```\nrun --layout lotus\n```\n- next: **profile**"
        let read = blocks(text)
        let kinds = read.map { block -> String in
            switch block {
            case .heading: "heading"
            case .paragraph: "paragraph"
            case .table: "table"
            case .code: "code"
            case .item: "item"
            case .quote: "quote"
            case .math: "math"
            case .rule: "rule"
            }
        }
        #expect(kinds == ["heading", "paragraph", "table", "code", "item"])
        #expect(HubRichText.document(of: text) == HubRichText.parse(text))
        // A long message reads fast: 2,000 lines well under a frame's budget of work each.
        let long = (0..<2_000).map { "Line \($0) with **bold**, `code` and $x_\($0)$." }.joined(separator: "\n")
        let started = Date()
        _ = HubRichText.document(of: long)
        let first = Date().timeIntervalSince(started)
        let again = Date()
        for _ in 0..<1_000 { _ = HubRichText.document(of: long) }
        #expect(Date().timeIntervalSince(again) < max(first, 0.05), "a message already read is not read again")
    }

    // MARK: Width

    /// The scroll views a view holds once laid out at a size.
    private func sideScrolls(in view: some View, width: CGFloat) -> (count: Int, height: CGFloat) {
        _ = NSApplication.shared
        let hosting = NSHostingView(rootView: view.frame(width: width))
        let height = hosting.fittingSize.height
        hosting.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: hosting.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        hosting.layoutSubtreeIfNeeded()
        func count(_ view: NSView) -> Int {
            (view is NSScrollView ? 1 : 0) + view.subviews.reduce(0) { $0 + count($1) }
        }
        let found = count(hosting)
        window.close()
        return (found, height)
    }

    @Test func aTableWiderThanTheHubScrollsOnItsOwnAndAWideHubShowsItWhole() {
        let table = "| Layout | Unknowns | Iterations per Newton solve | What we think happens there |\n|---|---|---|---|\n| Lotus | 58.8 M | 79 to 812 | The coarse levels lose the anisotropy |"
        let bubble = HubMessageBody(text: table, isOwner: false, time: nil)
        let narrow = sideScrolls(in: bubble, width: 260)
        let wide = sideScrolls(in: bubble, width: 1_200)
        #expect(narrow.count == 1, "a table wider than the hub scrolls sideways")
        #expect(wide.count == 0, "a hub wide enough shows it whole")
        // Never folded into lines: two rows and a line, whatever the width.
        #expect(abs(narrow.height - wide.height) < 20)
        // Code wider than the hub scrolls too.
        let code = HubMessageBody(text: "```\n" + String(repeating: "x", count: 200) + "\n```", isOwner: false, time: nil)
        #expect(sideScrolls(in: code, width: 260).count == 1)
    }

    @Test func aWiderHubGivesAMessageMoreWidth() throws {
        var team = HubMockupTeam()
        let long = String(repeating: "The solver needs more iterations on the Lotus layout than on the reference ones. ", count: 6)
        team.post(from: team.backend, to: [team.ceo], "**Result.** " + long, at: team.time(11, 8))
        team.post(from: nil, to: [team.backend], long, at: team.time(11, 9))
        let conversation = SessionLinkConversation(agents: [team.backend])
        let summary = team.summary(of: conversation)
        func height(_ width: CGFloat) -> CGFloat {
            let messages = team.posts(of: conversation).map { HubTranscriptMessage(post: $0, position: .single) }
            let thread = VStack(spacing: 8) {
                ForEach(messages) { message in
                    HubMessageRow(message: message, author: summary.members.first, namesAuthor: false, link: team.link)
                }
            }
            return NSHostingView(rootView: thread.frame(width: width)).fittingSize.height
        }
        // No cap at 340 or 300 points any more: twice the width, clearly fewer lines.
        #expect(height(1_000) < height(500) * 0.75)
    }

    // MARK: Renders

    @Test func renderARichMessage() throws {
        let text = """
        ## Step 2: why Lotus is slow
        The solver needs **79 to 812** iterations on *Lotus*, against 10 to 19 on the reference layouts. See [the plan](https://example.com).

        | Layout | Unknowns | Iterations | Note |
        |:--|--:|--:|:--|
        | Lotus | 58.8 M | 79 to 812 | coarse levels lose the anisotropy |
        | Ref A | 12.1 M | 10 to 19 | fine |

        The residual follows $r_k = b - A x_k$, and the rate is bounded by

        $$
        \\frac{\\|e_k\\|_A}{\\|e_0\\|_A} \\le 2 \\left( \\frac{\\sqrt{\\kappa} - 1}{\\sqrt{\\kappa} + 1} \\right)^k
        $$

        1. Profile the coarse solve with `amgx --stats`
        2. Compare the two hierarchies
           - same smoother
           - other strength threshold

        > Nothing is merged before your yes.

        ```
        ┌──────┐   ┌──────┐   ┌────────┐
        │ CEO  ├──▶│ CTO  ├──▶│ Layout │
        └──────┘   └──────┘   └────────┘
        ```
        """
        for scheme in [ColorScheme.dark, .light] {
            for (width, name) in [(CGFloat(420), "narrow"), (760, "wide")] {
                let view = VStack(alignment: .leading, spacing: 10) {
                    HubBubble(post: HubMessageWordsTests.post(text), isOwner: false)
                    HubBubble(post: HubMessageWordsTests.post("Good. Use $\\kappa$ from **run 3** and tell me:\n- the rate\n- the cost"), isOwner: true)
                        .padding(.leading, HubThreadMetrics.ownerLeadingMargin)
                    HubBubble(post: HubMessageWordsTests.post("Plain words stay as they were, with `code`."), isOwner: false)
                }
                .padding(12)
                .frame(width: width)
                .background(Color.traceSurface)
                try ViewRenderer.write(view, named: "item57-rich-\(name)-\(scheme == .dark ? "dark" : "light")", size: CGSize(width: width, height: 900), scheme: scheme)
            }
        }
    }
}
