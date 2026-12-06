import AppKit
import CmuxFoundation
import CmuxTrace
import SwiftUI

/// Sizes of the approved conversation, in points. Its texts sit in line boxes 1.4 times their
/// font size, as the design sets them: one line of 13 pt is 18.2 high, of 12 pt 16.8, of 11 pt
/// 15.4, of 10 pt 14. The views below give their texts those boxes, so bubbles, cards and lines
/// keep the design's heights.
enum HubThreadMetrics {
    /// Side of a disc beside a group of messages.
    static let avatarSize: CGFloat = 26
    /// Gap between a disc and its bubbles.
    static let avatarGap: CGFloat = 8
    /// Line box of one line of 13 pt text: a conversation's title, a card's.
    static let textLine: CGFloat = 18.2
    /// Line box of an author's name, 12 pt.
    static let nameLine: CGFloat = 16.8
    /// Line box of the thread's small texts, 11 pt: the day, notices, delivery lines, who works.
    static let captionLine: CGFloat = 15.4
    /// Line box of a message's time, 10 pt.
    static let timeLine: CGFloat = 14
    /// What a 13 pt text needs between its lines, and half of it above and below, to fill line
    /// boxes of 18.2: the system sets such lines 16 pt apart.
    static let bodyLeading: CGFloat = 2.2

    /// The room the person's messages leave on the leading side, as wide as an agent's disc and
    /// its gap: a bubble takes the width the hub gives it (agreed plan, item 57: a wider sidebar
    /// gives wider text and tables), and who speaks still reads from the side it holds.
    static let ownerLeadingMargin: CGFloat = avatarSize + avatarGap
}

/// One message in a bubble, whole however long it is: the conversation scrolls, never the
/// message. Shaped as ChatBubbles draws its bubbles (``HubBubbleShape``): tighter corners where
/// it touches the bubble above or below in a group, the tail on the last one. The time sits at
/// the end of the last line when there is room there, else under it. The person's own is blue
/// with white text, on the right.
struct HubBubble: View {
    let post: SessionLinkPost
    /// The person's own: blue, with white text.
    let isOwner: Bool
    var showsTime = true
    /// Its place in its group, which shapes its corners and its tail.
    var position: HubBubblePosition = .single
    /// Opens the post's Message info; nil where the bubble already sits on that page.
    var info: (() -> Void)?

    /// Room between the words and the bubble's edges, in points. The name above a group and the
    /// delivery line under it line up with the words, at the same inset.
    static let horizontalPadding: CGFloat = 12
    static let verticalPadding: CGFloat = 8

    /// Whether the pointer is over the message: its Copy button shows then.
    @State private var isHovering = false

    var body: some View {
        let shape = HubBubbleShape(position: position, isOutgoing: isOwner)
        HubMessageBody(text: post.text, id: post.id, isOwner: isOwner, time: showsTime ? post.createdAt.formatted(.dateTime.hour().minute()) : nil)
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, Self.verticalPadding)
            // The tail's strip, on the sender's side.
            .padding(isOwner ? .trailing : .leading, HubBubbleShape.tailInset)
            .background(shape.fill(isOwner ? Color.tracePrimaryFill : Color.traceControl))
            .contentShape(shape)
            // Copy, at the corner while the pointer is over the message (item 58).
            .overlay(alignment: .topTrailing) {
                HubCopyCorner(text: HubConversationCopy.source(of: post), isShown: isHovering)
                    .padding(.trailing, isOwner ? HubBubbleShape.tailInset : 0)
            }
            .onHover { isHovering = $0 }
            .help(post.createdAt.formatted(date: .abbreviated, time: .shortened))
            .contextMenu {
                if let info {
                    Button(String(localized: "trace.hub.messageInfo", defaultValue: "Message info", bundle: .module), action: info)
                }
                Button(String(localized: "trace.link.copyMessage", defaultValue: "Copy message", bundle: .module)) {
                    HubMessageClipboard().copy(HubConversationCopy.source(of: post))
                }
            }
    }
}

/// What a bubble holds: a message of words and inline code alone as plain words; one with
/// Markdown, a table, a code block, a drawing or a formula as ``HubRichMessageView`` draws it.
/// The message is read once per post, and only when its row is drawn (``HubRichText/document(of:id:)``).
struct HubMessageBody: View {
    let text: String
    /// The post's id, the key its reading is kept by; nil for a text of no post.
    var id: String?
    let isOwner: Bool
    let time: String?

    /// Counts what is read, in tests; nil in the app.
    @Environment(\.hubTranscriptProbe) private var probe

    var body: some View {
        let document = HubRichText.document(of: text, id: id)
        let _ = probe?.noteDocument()
        if document.isPlain {
            HubMessageText(text: text, isOwner: isOwner, time: time)
        } else {
            HubRichMessageView(document: document, isOwner: isOwner, time: time)
        }
    }
}

/// A message's words and its time, as a bubble sets them: as wide as the words ask, up to the
/// room there is. The words are laid out twice: once with room for the time after their last
/// word, never drawn, which gives the bubble its size and the time its place; once as they
/// are, drawn over it and selectable, so what is selected and copied is the message alone.
struct HubMessageText: View {
    let text: String
    /// The person's own: white words on the app's blue.
    let isOwner: Bool
    /// When it was sent, as the thread writes it; nil where it is not shown.
    let time: String?

    @Environment(\.cmuxGlobalFontMagnificationPercent) private var percent

    var body: some View {
        let size = GlobalFontMagnification.scaledSize(13, percent: percent)
        let words = HubMessageWords.attributed(text, size: size, codeGround: codeGround)
        set(Text(words) + reserve)
            .hidden()
            .accessibilityHidden(true)
            .overlay(alignment: .topLeading) {
                set(Text(words))
                    .foregroundStyle(isOwner ? Color.white : Color.traceText)
                    .textSelection(.enabled)
            }
            .overlay(alignment: Alignment(horizontal: .trailing, vertical: .lastTextBaseline)) {
                if let time {
                    Text(time)
                        .cmuxFont(size: 10)
                        .foregroundStyle(isOwner ? Color.white.opacity(0.8) : Color.traceTertiary)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
            }
    }

    /// The room the time takes after the last word: two spaces and the time itself, in the
    /// time's size. It is never drawn.
    private var reserve: Text {
        guard let time else { return Text(verbatim: "") }
        return Text(verbatim: "\u{2002}\u{2002}" + time).font(.system(size: GlobalFontMagnification.scaledSize(10, percent: percent)))
    }

    /// The ground under code: a little lighter than the bubble.
    private var codeGround: Color {
        isOwner ? Color.white.opacity(0.16) : Color.traceHover
    }

    /// The words in the design's line boxes: 13 pt in boxes of 18.2.
    private func set(_ text: Text) -> some View {
        text
            .cmuxFont(size: 13)
            .lineSpacing(HubThreadMetrics.bodyLeading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, HubThreadMetrics.bodyLeading / 2)
    }
}

/// Puts a message's text on the pasteboard, in place of what was there.
@MainActor
struct HubMessageClipboard {
    /// Where it copies to: the system's pasteboard, or a test's own.
    var pasteboard: NSPasteboard = .general

    /// - Returns: Whether the text was copied.
    @discardableResult
    func copy(_ text: String) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}
