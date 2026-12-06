import CmuxFoundation
import SwiftUI

/// The field the person writes to a conversation's agents in, and its Send button. What they
/// type belongs to the hub, not to this view: a message that was refused stays here with the
/// reason above it.
struct HubComposer: View {
    /// Who the message goes to, as the field's placeholder names them: "Alpha and Bravo".
    let audience: String
    /// What the person is writing; kept in the window's model.
    @Binding var draft: String
    /// Why the last try was refused, nil when it was not.
    let refusal: String?
    /// Whether the field takes the keyboard now: the person just opened this conversation
    /// themselves. Never set when the hub shows a conversation by itself.
    var takesKeyboard = false
    /// Tells the hub the field took the keyboard, so it does not take it again.
    var keyboardTaken: () -> Void = {}
    /// Tells the hub whether the field has the keyboard, each time that changes: a page that
    /// covers the conversation keeps the keyboard for a field that had it.
    var keyboardChanged: (Bool) -> Void = { _ in }
    /// What Escape in the field does.
    var escape: () -> Void = {}
    /// Sends the draft as it stands.
    let send: () -> Void

    /// Side of the Send button and height of a one-line field, in points.
    static let controlSize: CGFloat = 32

    var body: some View {
        VStack(spacing: 0) {
            LinkDivider()
            VStack(alignment: .leading, spacing: 8) {
                if let refusal {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .cmuxFont(size: 11, weight: .semibold)
                        Text(refusal)
                            .cmuxFont(size: 12)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Color.traceError)
                    .padding(.horizontal, 4)
                    .accessibilityElement(children: .combine)
                }
                // The Send button stays at the foot of a field that grew.
                HStack(alignment: .bottom, spacing: 8) {
                    field
                    Button(action: sendIfWritten) {
                        Image(systemName: "arrow.up")
                            .cmuxFont(size: 13, weight: .semibold)
                    }
                    .buttonStyle(HubSendButtonStyle(size: Self.controlSize))
                    .disabled(isDraftEmpty)
                    .help(String(localized: "trace.hub.send", defaultValue: "Send", bundle: .module))
                    .accessibilityLabel(String(localized: "trace.hub.send", defaultValue: "Send", bundle: .module))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        // A field that goes away has the keyboard no more.
        .onDisappear { keyboardChanged(false) }
    }

    /// The field: one line tall while empty, its prompt on the caret's line, growing with the
    /// text up to six lines and then scrolling. Round ends on one line, the same corners on
    /// several: circular arcs, since a continuous corner as large as half the height leaves
    /// ticks at both ends.
    private var field: some View {
        HubMessageField(
            text: $draft, placeholder: placeholder, takesKeyboard: takesKeyboard,
            keyboardTaken: keyboardTaken, keyboardChanged: keyboardChanged, submit: sendIfWritten, escape: escape
        )
        .background(RoundedRectangle(cornerRadius: Self.controlSize / 2, style: .circular).fill(Color.traceField))
        .overlay(RoundedRectangle(cornerRadius: Self.controlSize / 2, style: .circular).strokeBorder(Color.traceSeparator, lineWidth: 1))
    }

    private var placeholder: String {
        String.localizedStringWithFormat(String(localized: "trace.hub.composerPlaceholder", defaultValue: "Message %@", bundle: .module), audience)
    }

    private var isDraftEmpty: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func sendIfWritten() {
        guard !isDraftEmpty else { return }
        send()
    }
}

/// The Send button as a disc: the app's blue with a white arrow while there is something to
/// send; the color of a control with a grey arrow while there is not, so it looks as
/// unavailable as it is.
private struct HubSendButtonStyle: ButtonStyle {
    /// The disc's diameter, in points.
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        HubSendButtonBody(size: size, configuration: configuration)
    }
}

/// Renders a ``HubSendButtonStyle`` button, tracking hover.
private struct HubSendButtonBody: View {
    let size: CGFloat
    let configuration: ButtonStyle.Configuration

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .foregroundStyle(isEnabled ? Color.white : Color.traceTertiary)
            .frame(width: size, height: size)
            .background(Circle().fill(fill))
            .contentShape(Circle())
            .onHover { isHovering = $0 }
    }

    private var fill: Color {
        guard isEnabled else { return .traceControl }
        return isHovering || configuration.isPressed ? .tracePrimaryHover : .tracePrimaryFill
    }
}
