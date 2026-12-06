import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The "…" menu of a row: there while the pointer is over the row or the keyboard is on the
/// menu, so it is reached without a pointer too, and gone at rest.
struct HubDetailsMoreMenu<Items: View>: View {
    /// Whether the row asks for it.
    let isRevealed: Bool
    @ViewBuilder let items: () -> Items

    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let isVisible = isRevealed || isFocused
        Menu {
            items()
        } label: {
            Image(systemName: "ellipsis")
                .cmuxFont(size: 11, weight: .semibold)
                .foregroundStyle(isHovered ? Color.traceText : Color.traceSecondary)
                .frame(width: TraceMetrics.rowButtonSize, height: TraceMetrics.rowButtonSize)
                .background(
                    RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                        .fill(isHovered ? Color.traceControl : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .focused($isFocused)
        .onHover { isHovered = $0 }
        .opacity(isVisible ? 1 : 0)
        .allowsHitTesting(isVisible)
        .animation(.easeOut(duration: 0.12), value: isVisible)
        .help(String(localized: "trace.dashboard.more", defaultValue: "More", bundle: .module))
    }
}

extension Color {
    /// The ground of a member's disc on the Details page: 24 % of the member's color mixed into
    /// the page's canvas in OKLCH, as the mock-up asks. The values are worked out once, like the
    /// member colors themselves, and follow their order. (``HubAvatar`` tints the hub's surface
    /// instead, which reads lighter and warmer on the canvas.)
    static func traceMemberDiscOnCanvas(_ index: Int) -> Color {
        let palette: [(dark: UInt32, light: UInt32)] = [
            (0x333545, 0xD7CFE7),
            (0x2C3845, 0xC4D8D8),
            (0x363445, 0xE6CBD7),
            (0x263B47, 0xD0D7C6),
            (0x393343, 0xE3CFC6),
            (0x2E3746, 0xC6D7DD),
            (0x343545, 0xDECDDF),
            (0x273943, 0xD7D4C4),
            (0x323644, 0xCDD3E8),
            (0x2B3845, 0xC7D8D3),
        ]
        let entry = palette[((index % palette.count) + palette.count) % palette.count]
        return Color(dark: entry.dark, light: entry.light)
    }
}

/// A member's disc on the Details page: its initials in its color, on that color mixed into
/// the page's canvas.
struct HubDetailsAvatar: View {
    let member: HubMember

    @Environment(\.cmuxGlobalFontMagnificationPercent) private var magnificationPercent

    var body: some View {
        Text(HubInitials.of(member.member.name))
            .cmuxFont(size: 11, weight: .bold)
            .foregroundStyle(Color.traceMember(member.index))
            .lineLimit(1)
            // The disc keeps its size: magnified initials are set smaller rather than spill.
            .minimumScaleFactor(0.5)
            .frame(width: HubDetailsMetrics.avatarSize - 6)
            // At the app's own text size the initials sit where the mock-up's browser sets
            // 11 pt text, half a point under the middle; magnified, they are centered.
            .frame(height: magnificationPercent > 100 ? nil : HubDetailsMetrics.smallLineHeight, alignment: .bottom)
            .frame(width: HubDetailsMetrics.avatarSize, height: HubDetailsMetrics.avatarSize)
            .background(Circle().fill(Color.traceMemberDiscOnCanvas(member.index)))
    }
}

/// A row's model: provider and model, then for a hire the effort it was started with, on one
/// line where the column holds it ("Claude Opus 5.5 · high"), else the effort under the model.
/// The effort is never the part that is cut.
struct HubDetailsModelCell: View {
    /// Provider and model as a person says them.
    let name: String
    /// The effort a hire was started with; nil for a session the person linked.
    let effort: String?
    /// The raw id of the model, for who wants the exact one; nil while unknown.
    let modelID: String?

    var body: some View {
        Group {
            if let effort, !effort.isEmpty {
                ViewThatFits(in: .horizontal) {
                    line(name + " · " + effort)
                    VStack(alignment: .leading, spacing: 1) {
                        line(name)
                        Text(effort)
                            .cmuxFont(size: 12)
                            .foregroundStyle(Color.traceTertiary)
                            .lineLimit(1)
                    }
                }
            } else {
                line(name)
            }
        }
        // The id the session itself goes by, for who wants the exact model.
        .help(modelID ?? name)
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .cmuxFont(size: 13)
            .foregroundStyle(Color.traceSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

/// What stands before a row's disc: nothing at the top of the team, else the connector that
/// ties the row to the one it stands under, further in at each level.
struct HubDetailsConnector: View {
    /// How many members stand above the row in its reporting line.
    let depth: Int

    var body: some View {
        if depth > 0 {
            let level = min(depth, HubDetailsMetrics.maximumDrawnDepth)
            HubDetailsElbow()
                .stroke(Color.traceSeparator, lineWidth: 1)
                .frame(width: HubDetailsMetrics.elbowSize.width, height: HubDetailsMetrics.elbowSize.height)
                .padding(.leading, HubDetailsMetrics.elbowLeading + CGFloat(level - 1) * HubDetailsMetrics.levelIndent)
                .padding(.trailing, HubDetailsMetrics.elbowTrailing)
                // Raised so its foot meets the middle of the disc.
                .padding(.bottom, HubDetailsMetrics.elbowLift)
        }
    }
}

/// The disc of a hire on its way in: its initials inside a dashed ring, with no ground: it is
/// no member yet. The initials are in the color the team keeps for it, the one it will have
/// as a member; in a caption's grey for a hire that did not start, which holds no color.
struct HubDetailsPendingAvatar: View {
    let name: String
    /// The color the team keeps for it; nil for a hire that did not start.
    var colorIndex: Int?

    var body: some View {
        Text(HubInitials.of(name))
            .cmuxFont(size: 11, weight: .bold)
            .foregroundStyle(colorIndex.map(Color.traceMember) ?? Color.traceTertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: HubDetailsMetrics.avatarSize - 6)
            .frame(width: HubDetailsMetrics.avatarSize, height: HubDetailsMetrics.avatarSize)
            .background(Circle().strokeBorder(Color.traceMuted, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .accessibilityHidden(true)
    }
}

/// The connector that ties a member to the one above it: down the left side of its box, round
/// the corner, and along the bottom to the member's disc.
struct HubDetailsElbow: Shape {
    /// Radius of the corner, to the middle of the line.
    private static let cornerRadius: CGFloat = 5.5

    func path(in rect: CGRect) -> Path {
        // The line is one point wide and stays inside the box, half a point from its edges.
        let left = rect.minX + 0.5
        let bottom = rect.maxY - 0.5
        var path = Path()
        path.move(to: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: left, y: bottom - Self.cornerRadius))
        path.addArc(
            center: CGPoint(x: left + Self.cornerRadius, y: bottom - Self.cornerRadius),
            radius: Self.cornerRadius, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: bottom))
        return path
    }
}

/// The small label after a member's name: "CEO", "Lead" or "Manager".
struct HubDetailsTagView: View {
    let tag: HubDetailsTag

    var body: some View {
        Text(tag.text)
            .cmuxFont(size: 10, weight: .semibold)
            .foregroundStyle(Color.traceSecondary)
            .lineLimit(1)
            .fixedSize()
            // At the bottom of its 14 point line, where the mock-up's browser sets 10 pt text.
            .hubDetailsHeight(HubDetailsTagMetrics.lineHeight, alignment: .bottom)
            .padding(.horizontal, HubDetailsTagMetrics.horizontalPadding)
            .hubDetailsHeight(HubDetailsTagMetrics.height)
            .background(RoundedRectangle(cornerRadius: HubDetailsTagMetrics.cornerRadius, style: .continuous).fill(Color.traceControl))
    }
}

/// A button that reads as a link: the app's blue, dimmed while pressed.
struct HubDetailsLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.traceAccentText)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
