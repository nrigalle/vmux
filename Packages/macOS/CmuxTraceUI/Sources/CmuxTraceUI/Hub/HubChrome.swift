import CmuxFoundation
import SwiftUI

/// The bar at the top of a page opened from a conversation (its members, a message's info):
/// back where the conversation has it, the page's title, and room for one control.
struct HubPageHeader<Trailing: View>: View {
    private let title: String
    private let back: () -> Void
    private let trailing: Trailing

    /// - Parameters:
    ///   - title: The page's name.
    ///   - back: Returns to the conversation.
    ///   - trailing: The page's one control, at the right end.
    init(title: String, back: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.back = back
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 8) {
            HubBackButton(
                help: String(localized: "trace.link.backToConversation", defaultValue: "Back to conversation", bundle: .module),
                action: back
            )
            Text(title)
                .cmuxFont(size: 13, weight: .bold)
                .foregroundStyle(Color.traceText)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(height: LinkPanelHeaderMetrics.height)
    }
}

extension HubPageHeader where Trailing == EmptyView {
    /// A header with no control of its own.
    init(title: String, back: @escaping () -> Void) {
        self.init(title: title, back: back) { EmptyView() }
    }
}

/// The blue chevron that leads back: 28 pt square, at the same place on every screen of the hub.
struct HubBackButton: View {
    /// Where it leads, said in its tooltip and to VoiceOver.
    let help: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .cmuxFont(size: 13, weight: .semibold)
                .foregroundStyle(Color.traceAccentText)
                .frame(width: TraceMetrics.controlHeight, height: TraceMetrics.controlHeight)
                .background(
                    RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                        .fill(isHovering ? Color.traceControl : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hubFirstClick()
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A quiet action in the app's blue, for what a row or a line offers: text alone, underlined
/// under the pointer.
struct HubTextButtonStyle: ButtonStyle {
    /// Text size in points.
    var size: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        HubTextButtonBody(size: size, configuration: configuration)
    }
}

/// Renders a ``HubTextButtonStyle`` button, tracking hover.
private struct HubTextButtonBody: View {
    let size: CGFloat
    let configuration: ButtonStyle.Configuration

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .cmuxFont(size: size)
            .lineLimit(1)
            .underline(isHovering && isEnabled)
            .foregroundStyle(Color.traceAccentText)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            // Taller than its letters, so it is easy to hit.
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

/// A 28 pt square control of the hub's headers that opens a menu: "…" unless told otherwise.
struct HubMenuButton<Content: View>: View {
    private let systemImage: String
    private let help: String
    private let content: Content

    @State private var isHovering = false

    /// - Parameters:
    ///   - systemImage: The glyph on the control.
    ///   - help: What the menu holds, said in its tooltip and to VoiceOver.
    ///   - content: The menu's items.
    init(systemImage: String = "ellipsis", help: String, @ViewBuilder content: () -> Content) {
        self.systemImage = systemImage
        self.help = help
        self.content = content()
    }

    var body: some View {
        Menu {
            content
        } label: {
            Image(systemName: systemImage)
                .cmuxFont(size: 12, weight: .semibold)
                .foregroundStyle(Color.traceText)
                .frame(width: TraceMetrics.controlHeight, height: TraceMetrics.controlHeight)
                .background(
                    RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                        .fill(isHovering ? Color.traceHover : Color.traceControl)
                )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .hubFirstClick()
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A 28 pt text button of the hub's headers, which can stay lit while what it opened shows:
/// pressing it again closes that.
struct HubHeaderButtonStyle: ButtonStyle {
    /// Whether what the button opens is showing now.
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        HubHeaderButtonBody(isOn: isOn, configuration: configuration)
    }
}

/// Renders a ``HubHeaderButtonStyle`` button, tracking hover.
private struct HubHeaderButtonBody: View {
    let isOn: Bool
    let configuration: ButtonStyle.Configuration

    @State private var isHovering = false

    var body: some View {
        configuration.label
            .cmuxFont(size: 12, weight: .semibold)
            .lineLimit(1)
            .foregroundStyle(isOn ? Color.traceAccentText : Color.traceText)
            .padding(.horizontal, 12)
            .frame(height: TraceMetrics.controlHeight)
            .background(
                RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                    .fill(isOn ? Color.traceSelection : (isHovering ? Color.traceHover : Color.traceControl))
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
