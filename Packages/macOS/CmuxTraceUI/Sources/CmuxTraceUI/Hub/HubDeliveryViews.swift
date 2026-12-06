import CmuxFoundation
import CmuxTrace
import SwiftUI

/// How far a post's delivery went, under its bubble: one line for its recipients as a whole,
/// which opens Message info. Nothing for an agent's message sent to everyone: the normal case
/// stays quiet.
struct HubDeliveryLine: View {
    let post: SessionLinkPost
    let link: SessionLink
    /// Opens the post's Message info.
    var info: () -> Void = {}

    /// Text size of the lines, in points.
    private static let size: CGFloat = 11

    var body: some View {
        let delivery = HubDelivery(post: post)
        if delivery.progress != .quiet {
            Button(action: info) { mark(delivery) }
                .buttonStyle(HubMarkButtonStyle())
                .help(String(localized: "trace.hub.messageInfo", defaultValue: "Message info", bundle: .module))
            // At the inset of the words in the bubble above it.
            .padding(.horizontal, HubBubble.horizontalPadding)
        }
    }

    /// Shows the recipients' combined queued, sent or cancelled state.
    @ViewBuilder
    private func mark(_ delivery: HubDelivery) -> some View {
        Group {
            switch delivery.progress {
            case .quiet:
                EmptyView()
            case .sent:
                line(symbol: "checkmark", text: sentText)
            case let .partly(sent, total):
                line(
                    symbol: nil,
                    text: String.localizedStringWithFormat(
                        String(localized: "trace.hub.sentPartly", defaultValue: "Submitted to %lld of %lld", bundle: .module),
                        Int64(sent), Int64(total)
                    )
                )
            case .sending:
                    if let message = delivery.open.first {
                    LinkDeliveryLine(message: message, link: link, size: Self.size, showsEveryGlyph: false)
                }
            case .notSent:
                if let message = delivery.dropped.first {
                    LinkDeliveryLine(message: message, link: link, size: Self.size, showsEveryGlyph: false)
                }
            }
        }
        .frame(height: HubThreadMetrics.captionLine)
    }

    /// Names the recipients once the whole post is sent.
    private var sentText: String {
        let sent = String(localized: "trace.link.sent", defaultValue: "Sent", bundle: .module)
        guard post.deliveries.count > 1 else { return sent }
        let names = post.deliveries.compactMap { link.member(inPanel: $0.to)?.name }.formatted(.list(type: .and, width: .narrow))
        return String.localizedStringWithFormat(String(localized: "trace.hub.deliverySentTo", defaultValue: "Sent to %@", bundle: .module), names)
    }

    /// A caption, led by a glyph when its state has one.
    private func line(symbol: String?, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .cmuxFont(size: Self.size - 2, weight: .semibold)
            }
            Text(text)
                .cmuxFont(size: Self.size)
                .lineLimit(1)
        }
        .foregroundStyle(Color.traceTertiary)
        .accessibilityElement(children: .combine)
    }
}

/// The delivery mark as a control: it reads like a caption and underlines under the pointer.
private struct HubMarkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HubMarkButtonBody(configuration: configuration)
    }
}

/// Renders a ``HubMarkButtonStyle`` button, tracking hover.
private struct HubMarkButtonBody: View {
    let configuration: ButtonStyle.Configuration

    @State private var isHovering = false

    var body: some View {
        configuration.label
            .underline(isHovering)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

