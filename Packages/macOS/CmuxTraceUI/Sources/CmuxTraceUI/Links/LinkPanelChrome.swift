internal import AppKit
import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The panel's leading edge: a hairline with an 8 pt band inside the panel to grab. Dragging it
/// left widens the panel, double-click returns to the default width. The band stays inside the
/// panel so it never takes a click meant for a terminal.
struct LinkPanelEdge: View {
    /// The panel's width, in points.
    let width: CGFloat
    /// Narrowest and widest the panel may be.
    let range: ClosedRange<CGFloat>
    /// Sets the panel's width, already clamped to `range`.
    let resize: (CGFloat) -> Void
    /// Back to the default width.
    let reset: () -> Void

    @State private var isHovering = false
    @State private var dragStart: CGFloat?

    var body: some View {
        let isActive = isHovering || dragStart != nil
        Rectangle()
            .fill(isActive ? Color.traceAccent : Color.traceSeparator)
            .frame(width: isActive ? 2 : 1)
            .frame(width: 8, alignment: .leading)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in
                isHovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStart ?? width
                        dragStart = start
                        // The edge is the panel's left side: moving left makes it wider.
                        resize(min(max(start - value.translation.width, range.lowerBound), range.upperBound))
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded(reset))
            .help(String(localized: "trace.sidebar.dividerHelp", defaultValue: "Drag to resize. Double-click to reset.", bundle: .module))
            .accessibilityHidden(true)
    }
}

/// A one-pixel separator between the hub's regions.
struct LinkDivider: View {
    var body: some View {
        Rectangle().fill(Color.traceSeparator).frame(height: 1)
    }
}

/// The panel header's height, and the size and place of its hide button, shown only where the
/// window has no title bar to hold the switch.
enum LinkPanelHeaderMetrics {
    static let height: CGFloat = 52
    /// Line box of the hub's title, 14 pt, as the design sets its list: 1.35 times the text.
    static let titleLine: CGFloat = 18.9
    /// Line box of the line under it, 11 pt.
    static let captionLine: CGFloat = 14.85
    static let hideButtonSize: CGFloat = 28
    static let hideButtonTrailingInset: CGFloat = 4
}

/// The hub's title. A workspace with one team shows the workspace's name; with several, the
/// title names the team shown by its members and opens a menu to switch to another.
struct LinkPanelTitle: View {
    /// The link shown.
    let link: SessionLink
    /// Every running link of the workspace, oldest first.
    let links: [SessionLink]
    /// The workspace's name, nil when it is not known.
    var title: String?
    let choose: (SessionLink) -> Void

    var body: some View {
        if links.count > 1 {
            Menu {
                ForEach(links) { other in
                    Button {
                        choose(other)
                    } label: {
                        if other.id == link.id {
                            Label(Self.name(of: other), systemImage: "checkmark")
                        } else {
                            Text(Self.name(of: other))
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(Self.name(of: link))
                        .cmuxFont(size: 14, weight: .bold)
                        .foregroundStyle(Color.traceText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .cmuxFont(size: 10, weight: .semibold)
                        .foregroundStyle(Color.traceSecondary)
                }
                // As tall as the title alone, so the line under it sits where it does without
                // the menu.
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            // As wide as its names ask, up to the room the header's buttons leave.
            .fixedSize(horizontal: false, vertical: true)
            .help(String(localized: "trace.link.switchLink", defaultValue: "Show another team", bundle: .module))
        } else {
            Text(link.projectName.flatMap { $0.isEmpty ? nil : $0 } ?? title.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "trace.link.header", defaultValue: "Team", bundle: .module))
                .cmuxFont(size: 14, weight: .bold)
                .foregroundStyle(Color.traceText)
                .lineLimit(1)
        }
    }

    /// The kept project name, falling back to member names for an unnamed team.
    static func name(of link: SessionLink) -> String {
        link.projectName.flatMap { $0.isEmpty ? nil : $0 } ?? link.currentMembers.map(\.name).formatted(.list(type: .and, width: .narrow))
    }
}

/// The quiet line under the chat list: what the team's sessions cost so far, at API prices, and
/// how many messages they submitted to each other in the last minute. It replaces the old message
/// limit: nothing stops the team, the person sees how fast it goes.
struct LinkFooter: View {
    /// What the members' sessions cost so far; nil when none of them is known yet.
    let cost: PricedCost?
    /// When each member message was submitted.
    let messageDates: [Date]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let text = LinkFooterText.make(cost: cost, messageDates: messageDates, now: context.date)
            if !text.isEmpty {
                VStack(spacing: 0) {
                    LinkDivider()
                    // Plain digits, as the design draws its figures.
                    Text(text)
                        .cmuxFont(size: 11)
                        .foregroundStyle(Color.traceTertiary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .frame(height: 32)
                }
            }
        }
    }
}

/// The footer's words, apart from the view so they are plain values to test.
enum LinkFooterText {
    /// How far back "per minute" looks, in seconds.
    static let rateWindow: TimeInterval = 60

    /// "$8.42 API eq. for these sessions · 12 sent/min", each part left out when it has nothing
    /// to say. The cost is the members' sessions' own, whatever they did before the link.
    static func make(cost: PricedCost?, messageDates: [Date], now: Date, format: TraceFormat = TraceFormat()) -> String {
        var parts: [String] = []
        if let cost, cost.usd > 0 {
            parts.append(String.localizedStringWithFormat(String(localized: "trace.link.sessionsCost", defaultValue: "%@ API eq. for these sessions", bundle: .module), format.cost(cost)))
        }
        let recent = messageDates.filter { $0 <= now && now.timeIntervalSince($0) < rateWindow }.count
        if recent > 0 {
            parts.append(String.localizedStringWithFormat(String(localized: "trace.link.sentRate", defaultValue: "%lld sent/min", bundle: .module), Int64(recent)))
        }
        return parts.joined(separator: " · ")
    }
}
