import AppKit
import CmuxFoundation
import SwiftUI

/// A message with something to draw beyond words (agreed plan, item 57): its blocks one under
/// the other, each as wide as the bubble lets it. Tables, code and formulas wider than that
/// scroll sideways on their own, and are never cut or folded into lines. The time sits under
/// the last block, at the trailing edge.
struct HubRichMessageView: View {
    let document: HubRichDocument
    /// The person's own: white on the app's blue.
    let isOwner: Bool
    /// When it was sent; nil for a message of a run that is not its last.
    let time: String?

    @Environment(\.cmuxGlobalFontMagnificationPercent) private var percent

    /// Room between two blocks, in points.
    private static let blockSpacing: CGFloat = 8

    var body: some View {
        let style = HubRichStyle(size: GlobalFontMagnification.scaledSize(13, percent: percent), isOwner: isOwner)
        VStack(alignment: .leading, spacing: Self.blockSpacing) {
            ForEach(Array(document.blocks.enumerated()), id: \.offset) { _, block in
                HubRichBlockView(block: block, style: style)
            }
            if let time {
                Text(time)
                    .cmuxFont(size: 10)
                    .foregroundStyle(isOwner ? Color.white.opacity(0.8) : Color.traceTertiary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The colors and sizes a rich message is drawn with.
struct HubRichStyle: Equatable {
    /// The size of the words, in points, the app's magnification applied.
    let size: CGFloat
    let isOwner: Bool

    var text: Color { isOwner ? .white : .traceText }
    var quiet: Color { isOwner ? Color.white.opacity(0.8) : .traceSecondary }
    /// The ground under code, a block of it or a span.
    var codeGround: Color { isOwner ? Color.white.opacity(0.16) : .traceHover }
    var line: Color { isOwner ? Color.white.opacity(0.35) : .traceSeparator }
    var link: Color { isOwner ? .white : .traceAccentText }
}

/// One block of a rich message.
struct HubRichBlockView: View {
    let block: HubRichBlock
    let style: HubRichStyle

    var body: some View {
        switch block {
        case let .paragraph(inlines):
            words(inlines)
        case let .heading(level, inlines):
            words(inlines, size: style.size + (level == 1 ? 5 : level == 2 ? 3 : 1), weight: .semibold)
                .accessibilityAddTraits(.isHeader)
        case let .item(marker, depth, inlines):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker)
                    .font(.system(size: style.size))
                    .foregroundStyle(style.quiet)
                    .monospacedDigit()
                    .fixedSize()
                words(inlines)
            }
            .padding(.leading, CGFloat(depth) * 16)
        case let .quote(inlines):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(style.line).frame(width: 3)
                words(inlines, color: style.quiet)
            }
            .fixedSize(horizontal: false, vertical: true)
        case let .code(code):
            HubRichSideScroll {
                Text(code)
                    .font(.system(size: style.size - 1, design: .monospaced))
                    .foregroundStyle(style.text)
                    .lineSpacing(1)
                    .fixedSize()
                    .textSelection(.enabled)
                    .padding(8)
            }
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(style.codeGround))
        case let .table(table):
            HubRichSideScroll {
                HubRichTableView(table: table, style: style)
            }
        case let .math(latex, source):
            if let formula = HubMath.formula(latex, size: style.size + 2, isDisplay: true) {
                HubRichSideScroll {
                    Image(nsImage: formula.image)
                        .renderingMode(.template)
                        .foregroundStyle(style.text)
                        .padding(.vertical, 2)
                        .accessibilityLabel(latex)
                }
            } else {
                // LaTeX that does not read: its source, as written.
                words([.text(AttributedString(source))])
            }
        case .rule:
            Rectangle().fill(style.line).frame(height: 1)
        }
    }

    /// A text of the message: wrapped at the width it is given, selectable.
    private func words(_ inlines: [HubRichInline], size: CGFloat? = nil, weight: Font.Weight = .regular, color: Color? = nil) -> some View {
        HubRichWords.text(inlines, style: style, size: size ?? style.size, weight: weight)
            .foregroundStyle(color ?? style.text)
            .tint(style.link)
            .lineSpacing(HubThreadMetrics.bodyLeading)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Builds the one `Text` of a line of pieces: words, code spans, and formulas set on the
/// baseline as images.
@MainActor
enum HubRichWords {
    /// - Parameters:
    ///   - size: The size of the words, in points.
    ///   - weight: The weight of the words; bold and italic of the Markdown come over it.
    static func text(_ inlines: [HubRichInline], style: HubRichStyle, size: CGFloat, weight: Font.Weight = .regular) -> Text {
        inlines.reduce(Text(verbatim: "")) { text, inline in
            switch inline {
            case let .text(words):
                return text + Text(words).font(.system(size: size, weight: weight))
            case let .code(code):
                var run = AttributedString(code)
                run.font = .system(size: size - 1, design: .monospaced)
                run.backgroundColor = style.codeGround
                return text + Text(run)
            case let .math(latex, source):
                // A point larger than the words: the math face runs small beside the system's.
                guard let formula = HubMath.formula(latex, size: size + 1, isDisplay: false) else {
                    // LaTeX that does not read: its source, as written.
                    return text + Text(verbatim: source).font(.system(size: size, weight: weight))
                }
                return text + Text(Image(nsImage: formula.image).renderingMode(.template)).baselineOffset(-formula.descent)
            }
        }
    }
}

extension HubRichWords {
    /// How many characters a line of pieces shows, formulas counted by their source.
    static func length(of inlines: [HubRichInline]) -> Int {
        inlines.reduce(0) { count, inline in
            switch inline {
            case let .text(words): count + words.characters.count
            case let .code(code): count + code.count
            case let .math(_, source): count + source.count
            }
        }
    }
}

/// Shows its content whole when it fits the width, else in a sideways scroll of its own: a
/// table or a drawing is never cut and never folded.
struct HubRichSideScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            content
            ScrollView(.horizontal, showsIndicators: true) {
                content
            }
        }
    }
}

/// A pipe table as a grid: each column as wide as its widest cell, the header row set apart,
/// lines between rows. A long cell wraps between words past ``cellWidth``, never inside one.
struct HubRichTableView: View {
    let table: HubRichTable
    let style: HubRichStyle

    /// Widest a cell's text gets before it wraps, in points.
    static let cellWidth: CGFloat = 360

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(table.header.enumerated()), id: \.offset) { column, cell in
                    self.cell(cell, column: column, isHeader: true)
                }
            }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                Rectangle().fill(style.line).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                        self.cell(cell, column: column, isHeader: false)
                    }
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(style.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .fixedSize()
    }

    /// Most characters a cell holds on one line; a longer one is set ``cellWidth`` wide.
    static let cellCharacters = 56

    /// One cell: its words on one line, or for a long cell wrapped between words at ``cellWidth``.
    @ViewBuilder
    private func cell(_ inlines: [HubRichInline], column: Int, isHeader: Bool) -> some View {
        let alignment = column < table.alignments.count ? table.alignments[column] : .leading
        let side: Alignment = alignment == .center ? .center : alignment == .trailing ? .trailing : .leading
        let words = HubRichWords.text(inlines, style: style, size: style.size, weight: isHeader ? .semibold : .regular)
            .foregroundStyle(style.text)
            .tint(style.link)
            .multilineTextAlignment(alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
        Group {
            if HubRichWords.length(of: inlines) > Self.cellCharacters {
                words.frame(width: Self.cellWidth, alignment: side).fixedSize(horizontal: false, vertical: true)
            } else {
                words.fixedSize()
            }
        }
        .textSelection(.enabled)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        // As wide as its column and as tall as its row: the header's ground has no gap.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side)
        .background(isHeader ? style.codeGround : Color.clear)
    }
}
