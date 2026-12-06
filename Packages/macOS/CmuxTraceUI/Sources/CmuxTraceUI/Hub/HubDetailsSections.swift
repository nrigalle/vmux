internal import AppKit
import CmuxFoundation
import SwiftUI

/// The page's top: the team's title over one line on its size and age, and the way back.
struct HubDetailsHeader: View {
    let title: String
    let subtitle: String
    let back: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .cmuxFont(size: 20, weight: .bold)
                    .foregroundStyle(Color.traceText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .hubDetailsHeight(HubDetailsMetrics.titleLineHeight)
                    .help(title)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceTertiary)
                    .lineLimit(1)
                    .hubDetailsCaptionLine()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: back) {
                Text(String(localized: "trace.hub.details.back", defaultValue: "Back to terminals", bundle: .module))
                    .cmuxFont(size: 12, weight: .semibold)
                    .hubDetailsCaptionLine()
            }
            .buttonStyle(TraceButtonStyle(kind: .secondary))
            .hubFirstClick()
            // Escape also leaves the page when the keyboard is somewhere that lets it through.
            .keyboardShortcut(.cancelAction)
        }
    }
}

/// The shared brief in a card; a quiet line when the team has none. A brief longer than a few
/// lines is folded, so the team's table stays in sight under it.
struct HubDetailsBriefCard: View {
    let brief: String
    /// The card's width, which says how many lines the brief takes.
    let width: CGFloat
    /// The app's font magnification.
    var scale: CGFloat = 1

    @State private var isExpanded = false

    /// Lines a folded brief shows.
    static let foldedLines = 4
    private static let horizontalPadding: CGFloat = 16

    var body: some View {
        let isLong = Self.lineCount(of: brief, width: width - 2 * Self.horizontalPadding, scale: scale) > Self.foldedLines
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "trace.hub.details.brief", defaultValue: "Brief", bundle: .module))
                .cmuxFont(size: 12, weight: .semibold)
                .foregroundStyle(Color.traceSecondary)
                .hubDetailsCaptionLine()
            Text(brief.isEmpty ? String(localized: "trace.link.noBrief", defaultValue: "No shared brief.", bundle: .module) : brief)
                .cmuxFont(size: 13)
                .foregroundStyle(brief.isEmpty ? Color.traceTertiary : Color.traceText)
                .lineSpacing(lineSpacing)
                // Never cut without the button that shows the rest.
                .lineLimit(isLong && !isExpanded ? Self.foldedLines : nil)
                // Half of what the line height adds, above the first line and under the last.
                .padding(.vertical, lineSpacing / 2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if isLong {
                Button {
                    isExpanded.toggle()
                } label: {
                    Text(isExpanded
                        ? String(localized: "trace.hub.details.briefLess", defaultValue: "Show less", bundle: .module)
                        : String(localized: "trace.hub.details.briefMore", defaultValue: "Show more", bundle: .module))
                        .cmuxFont(size: 12)
                        .hubDetailsCaptionLine()
                        .contentShape(Rectangle())
                }
                .buttonStyle(HubDetailsLinkButtonStyle())
            }
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: TraceMetrics.surfaceRadius, style: .continuous).fill(Color.traceSurface))
    }

    /// What the mock-up's line height adds between lines, grown with larger text.
    private var lineSpacing: CGFloat {
        HubDetailsMetrics.textLineSpacing * max(1, scale)
    }

    /// How many lines a text takes at a width, in the brief's font.
    /// - Parameters:
    ///   - width: The room for the text, in points.
    ///   - scale: The app's font magnification.
    static func lineCount(of text: String, width: CGFloat, scale: CGFloat = 1) -> Int {
        guard !text.isEmpty, width > 0 else { return text.isEmpty ? 0 : 1 }
        let font = NSFont.systemFont(ofSize: 13 * scale)
        let height = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        ).height
        let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
        return Int((height / lineHeight).rounded())
    }
}

/// The table's header row: one title per column shown, over a hairline. It stays at the top
/// while the rows scroll under it.
struct HubDetailsHeaderRow: View {
    /// The columns that carry a title; the row's action has none.
    enum Column {
        case member, role, model, reportsTo, state
    }

    let columns: HubDetailsColumns

    /// A column's title, also measured to size its column.
    static func title(_ column: Column) -> String {
        switch column {
        case .member: String(localized: "trace.hub.details.column.member", defaultValue: "Member", bundle: .module)
        case .role: String(localized: "trace.hub.details.column.role", defaultValue: "Role", bundle: .module)
        case .model: String(localized: "trace.hub.details.column.model", defaultValue: "Model", bundle: .module)
        case .reportsTo: String(localized: "trace.hub.details.column.reportsTo", defaultValue: "Reports to", bundle: .module)
        case .state: String(localized: "trace.hub.details.column.state", defaultValue: "State", bundle: .module)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: HubDetailsMetrics.columnSpacing) {
                title(.member, width: columns.member)
                if let width = columns.role { title(.role, width: width) }
                if let width = columns.model { title(.model, width: width) }
                if let width = columns.reportsTo { title(.reportsTo, width: width) }
                title(.state, width: columns.state)
                // The action has no title.
                Color.clear.frame(width: columns.action, height: 1)
            }
            .padding(.horizontal, HubDetailsMetrics.rowInset)
            .hubDetailsHeight(HubDetailsMetrics.headerRowHeight)
            LinkDivider()
        }
        // Opaque: the rows pass under it.
        .background(Color.traceCanvas)
        .accessibilityElement(children: .combine)
    }

    /// A column's title at the left of its column.
    private func title(_ column: Column, width: CGFloat) -> some View {
        Text(Self.title(column))
            .cmuxFont(size: 11, weight: .semibold)
            .foregroundStyle(Color.traceTertiary)
            .lineLimit(1)
            .hubDetailsSmallLine()
            .frame(width: width, alignment: .leading)
    }
}

/// Gives a view one of the mock-up's heights, grown with the app's font magnification so that
/// larger text keeps its room.
private struct HubDetailsHeight: ViewModifier {
    @Environment(\.cmuxGlobalFontMagnificationPercent) private var magnificationPercent
    /// The height in the mock-up, in points.
    let height: CGFloat
    let alignment: Alignment

    func body(content: Content) -> some View {
        content.frame(height: height * HubDetailsMetrics.growth(percent: magnificationPercent), alignment: alignment)
    }
}

extension View {
    /// Sets the view in one of the mock-up's heights, which grows with larger text.
    func hubDetailsHeight(_ height: CGFloat, alignment: Alignment = .center) -> some View {
        modifier(HubDetailsHeight(height: height, alignment: alignment))
    }

    /// Sets one line of 12 pt text in the 16 points the mock-up gives it, at the top of that
    /// line as its browser draws it: half a point above where centering would put it.
    func hubDetailsCaptionLine() -> some View {
        hubDetailsHeight(HubDetailsMetrics.captionLineHeight, alignment: .top)
    }

    /// Sets one line of 11 pt text in the 15 points the mock-up gives it, at the bottom of that
    /// line as its browser draws it: half a point under where centering would put it.
    func hubDetailsSmallLine() -> some View {
        hubDetailsHeight(HubDetailsMetrics.smallLineHeight, alignment: .bottom)
    }
}
