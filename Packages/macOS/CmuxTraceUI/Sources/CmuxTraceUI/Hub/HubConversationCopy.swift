import CmuxFoundation
import CmuxTrace
import SwiftUI

// Copying what he reads (agreed plan, item 58): one message as its source, the Markdown as it
// was written; a whole conversation as plain Markdown. No internal id is ever copied.

/// The text a copy puts on the pasteboard.
enum HubConversationCopy {
    /// A message as it was written, never as it is drawn.
    static func source(of post: SessionLinkPost) -> String {
        post.text
    }

    /// A conversation as Markdown, oldest first: for each message one line "**sender** to
    /// recipient, date and time", then its text, and a blank line before the next.
    /// - Parameters:
    ///   - posts: The conversation's posts, oldest first.
    ///   - format: The locale and calendar the dates are said in.
    static func markdown(of posts: [SessionLinkPost], in link: SessionLink, format: TraceFormat = TraceFormat()) -> String {
        guard !posts.isEmpty else { return "" }
        return posts.map { post in
            let date = post.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: format.locale, calendar: format.calendar, timeZone: format.calendar.timeZone))
                // Plain text: the narrow no-break space some locales put before "AM" becomes a space.
                .replacingOccurrences(of: "\u{202F}", with: " ")
            let heading = String.localizedStringWithFormat(
                String(localized: "trace.hub.copy.heading", defaultValue: "**%1$@** to %2$@, %3$@", bundle: .module), sender(of: post, in: link), recipients(of: post, in: link, format: format), date
            )
            return heading + "\n" + text(of: post)
        }.joined(separator: "\n\n") + "\n"
    }

    /// Who wrote a post: "You" for the person, else the member's name.
    private static func sender(of post: SessionLinkPost, in link: SessionLink) -> String {
        switch post.author {
        case .owner: String(localized: "trace.hub.you", defaultValue: "You", bundle: .module)
        case let .member(panelID): name(of: panelID, in: link)
        }
    }

    /// Who a post went to, each once in the order it was sent: "Backend, Frontend, and Tests";
    /// "you" for the person.
    private static func recipients(of post: SessionLinkPost, in link: SessionLink, format: TraceFormat) -> String {
        var seen = Set<UUID>()
        var names = post.deliveries.map(\.to).filter { $0 != SessionLink.ownerID && seen.insert($0).inserted }.map { name(of: $0, in: link) }
        if post.isToOwner { names.insert(String(localized: "trace.hub.copy.you", defaultValue: "you", bundle: .module), at: 0) }
        return names.formatted(.list(type: .and).locale(format.locale))
    }

    /// A member's name, also once it left.
    private static func name(of panelID: UUID, in link: SessionLink) -> String {
        link.member(inPanel: panelID)?.name ?? String(localized: "trace.hub.warning.someone", defaultValue: "A member that left", bundle: .module)
    }

    /// The post's plain words, unchanged.
    private static func text(of post: SessionLinkPost) -> String {
        post.text
    }
}

/// The small Copy button at a message's corner while the pointer is over it: one click copies
/// the message's source and shows a check for a moment.
struct HubCopyCorner: View {
    /// What a click copies.
    let text: String
    /// Whether the pointer is over the message.
    let isShown: Bool

    @State private var feedback: CopyFeedback?

    /// Side of the button, in points.
    private static let size: CGFloat = 22

    var body: some View {
        if isShown || feedback != nil {
            TraceIconButton(
                systemImage: feedback == .copied ? "checkmark" : "doc.on.doc",
                help: feedback == .copied
                    ? String(localized: "trace.hub.copied", defaultValue: "Copied", bundle: .module)
                    : String(localized: "trace.link.copyMessage", defaultValue: "Copy message", bundle: .module),
                size: Self.size,
                tint: feedback == .copied ? .traceSuccess : nil
            ) {
                feedback = HubMessageClipboard().copy(text) ? .copied : .nothingToCopy
            }
            .overlay(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).strokeBorder(Color.traceSeparator, lineWidth: 1))
            // Half over the corner: it hides no word of the message.
            .offset(x: Self.size / 3, y: -Self.size / 3)
            .task(id: feedback) {
                guard feedback != nil else { return }
                try? await Task.sleep(for: CopyFeedback.displayDuration)
                feedback = nil
            }
        }
    }
}

/// "Copy conversation" in a conversation's header: one click copies it whole as Markdown and
/// shows a check for a moment. No dialog.
struct HubCopyConversationButton: View {
    /// Builds the text when it is asked for: nothing is formatted while the thread is drawn.
    let markdown: () -> String

    @State private var feedback: CopyFeedback?

    var body: some View {
        TraceIconButton(
            systemImage: feedback == .copied ? "checkmark" : "doc.on.doc",
            help: feedback == .copied
                ? String(localized: "trace.hub.copied", defaultValue: "Copied", bundle: .module)
                : String(localized: "trace.hub.copyConversation", defaultValue: "Copy conversation", bundle: .module),
            size: TraceMetrics.controlHeight,
            tint: feedback == .copied ? .traceSuccess : nil
        ) {
            let text = markdown()
            feedback = !text.isEmpty && HubMessageClipboard().copy(text) ? .copied : .nothingToCopy
        }
        .hubFirstClick()
        .task(id: feedback) {
            guard feedback != nil else { return }
            try? await Task.sleep(for: CopyFeedback.displayDuration)
            feedback = nil
        }
    }
}
