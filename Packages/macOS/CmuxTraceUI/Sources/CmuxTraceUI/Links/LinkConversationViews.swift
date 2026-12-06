import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The visible delivery state: queued, sent or cancelled.
struct LinkDeliveryState: Equatable {
    enum Tone: Equatable { case onItsWay, sent, dropped }
    let symbol: String
    let text: String
    let tone: Tone

    /// Shows delivery without reading or warning about the terminal's prompt.
    init(message: SessionLinkMessage) {
        switch message.state {
        case .queued, .attempted:
            (symbol, text, tone) = ("clock", String(localized: "trace.link.queued", defaultValue: "Queued", bundle: .module), .onItsWay)
        case .sent:
            (symbol, text, tone) = ("checkmark", String(localized: "trace.link.sent", defaultValue: "Sent", bundle: .module), .sent)
        case .cancelled:
            (symbol, text, tone) = ("nosign", String(localized: "trace.link.cancelled", defaultValue: "Cancelled", bundle: .module), .dropped)
        }
    }
}

/// One delivery's queued, sent or cancelled state as a quiet caption.
struct LinkDeliveryLine: View {
    let message: SessionLinkMessage
    let link: SessionLink
    /// Text size in points: 12 on a page, 11 under a bubble.
    var size: CGFloat = 12
    /// Lines the sentence may take; nil for as many as it needs.
    var lineLimit: Int? = 1
    /// Whether the recipient's name leads the sentence: where a post went to several members
    /// and the line stands for one of them.
    var namesRecipient = false
    /// Whether a delivery that is merely on its way, or dropped, shows its glyph too: on a
    /// page that lists every recipient, not under a bubble.
    var showsEveryGlyph = true

    var body: some View {
        let state = LinkDeliveryState(message: message)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if showsEveryGlyph || state.tone == .sent {
                Image(systemName: state.symbol)
                    .cmuxFont(size: size - 2, weight: .semibold)
            }
            sentence(state.text)
                .cmuxFont(size: size)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: lineLimit != 1)
        }
        .foregroundStyle(Color.traceTertiary)
        .accessibilityElement(children: .combine)
    }

    /// The sentence, led by the recipient's name where the line stands for one of several.
    private func sentence(_ text: String) -> Text {
        guard namesRecipient, let name = link.member(inPanel: message.to)?.name else { return Text(text) }
        return Text(name).fontWeight(.semibold) + Text(verbatim: "  ") + Text(text)
    }
}
