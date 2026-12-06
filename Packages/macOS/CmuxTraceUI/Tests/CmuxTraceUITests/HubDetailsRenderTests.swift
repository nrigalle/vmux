import AppKit
import CmuxFoundation
import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// Draws the Details page to PNG files for a look beside its mock-up, when `TRACE_RENDER_DIR`
/// names a folder; otherwise these do nothing.
@MainActor
@Suite("Hub details renders")
struct HubDetailsRenderTests {
    /// The page for a team, as the app would show it.
    private func page(_ team: HubDetailsFixtures.Team, title: String = "Billing export", now: Date = HubDetailsFixtures.start.addingTimeInterval(3_600)) -> some View {
        HubDetailsContent(
            title: title,
            subtitle: HubDetailsHeading.subtitle(memberCount: team.link.members.count, startedAt: team.link.createdAt, now: now, format: HubDetailsFixtures.format),
            link: team.link,
            waits: team.waits,
            team: team.details,
            back: {},
            actions: { _ in HubDetailsRowActions(openTerminal: {}) }
        )
        .background(Color.traceCanvas)
    }

    private func write(_ view: some View, _ name: String, width: CGFloat = 880, height: CGFloat = 640, schemes: [ColorScheme] = [.dark, .light]) throws {
        for scheme in schemes {
            try ViewRenderer.write(view, named: "details-\(name)-\(scheme == .dark ? "dark" : "light")", size: CGSize(width: width, height: height), scheme: scheme)
        }
    }

    @Test func theMockupsTeamOnItsArtboard() throws {
        try write(page(HubDetailsFixtures.mockup()), "mockup-880")
    }

    @Test func aNarrowAndAWideTerminalArea() throws {
        let team = HubDetailsFixtures.mockup()
        try write(page(team), "mockup-620", width: 620)
        try write(page(team), "mockup-800", width: 800)
        try write(page(team), "mockup-1200", width: 1_200)
        try write(page(team), "mockup-1600", width: 1_600, schemes: [.dark])
    }

    @Test func longNamesAndRolesAndEveryState() throws {
        let team = HubDetailsFixtures.stretched()
        try write(page(team, title: "A workspace with a long name that will not fit on one line of the page"), "stretched-880", height: 760)
        try write(page(team, title: "A workspace with a long name that will not fit on one line of the page"), "stretched-620", width: 620, height: 760, schemes: [.dark])
        try write(page(team), "stretched-1200", width: 1_200, height: 760, schemes: [.dark])
        // Between them: the role under long names, and the narrowest page with every column.
        try write(page(team), "stretched-760", width: 760, height: 760, schemes: [.dark])
        try write(page(team), "stretched-905", width: 905, height: 760, schemes: [.dark])
        // The last rows of the narrow page, which the picture above cuts off.
        try writeScrolled(page(team), "stretched-620-scrolled-to-the-end", by: 10_000, size: CGSize(width: 620, height: 760))
    }

    /// One member whose prompt cannot be checked, the longest state there is: the role gives
    /// its column the room, on the artboard and on the narrowest pages of each shape.

    @Test func aTeamWithoutCEO() throws {
        try write(page(HubDetailsFixtures.withoutCEO(), title: "cmux"), "no-ceo-880", height: 420)
    }

    @Test func twelveMembers() throws {
        try write(page(HubDetailsFixtures.twelve()), "twelve-880")
    }

    @Test func introductionsOnTheirWay() throws {
        try write(page(HubDetailsFixtures.introducing()), "introducing-880")
        try write(page(HubDetailsFixtures.introducing()), "introducing-620", width: 620, schemes: [.dark])
    }

    /// The app's font magnification at its largest, and an area far smaller than any the page
    /// is meant for: nothing overlaps and nothing is lost, it only gets tight.
    @Test func largeTextAndATinyArea() throws {
        let team = HubDetailsFixtures.mockup()
        try write(page(team).environment(\.cmuxGlobalFontMagnificationPercent, 150), "large-text-880", schemes: [.dark])
        try write(page(team).environment(\.cmuxGlobalFontMagnificationPercent, 200), "largest-text-1200", width: 1_200, height: 760, schemes: [.dark])
        try write(page(team), "tiny-400", width: 400, height: 320, schemes: [.dark])
    }

    /// A brief of several paragraphs is folded, so the table stays in sight.
    @Test func aLongBrief() throws {
        try write(page(HubDetailsFixtures.longBrief()), "long-brief-880")
    }

    /// The rows scroll under the table's header row, which stays in sight.
    @Test func twelveMembersScrolled() throws {
        let team = HubDetailsFixtures.twelve()
        try writeScrolled(page(team), "twelve-880-scrolled-partly", by: 150)
        try writeScrolled(page(team), "twelve-880-scrolled-to-the-end", by: 10_000)
    }

    /// The "…" menu a row shows while the pointer is over it, here on the second row.
    @Test func theMoreMenuOfAHoveredRow() throws {
        let team = HubDetailsFixtures.mockup()
        for width in [CGFloat(880), 620] {
            try write(table(team, pageWidth: width) { $0 == 1 }, "hover-\(Int(width))", width: width, height: 360)
        }
    }

    /// The same menu beside every state a member can be in, the longest words included: it
    /// never sits on them.
    @Test func theMoreMenuBesideEveryState() throws {
        try write(table(HubDetailsFixtures.stretched(), pageWidth: 880) { _ in true }, "hover-every-state-880", height: 640, schemes: [.dark])
    }

    /// The table alone, with the "…" menu showing on the rows chosen by their place.
    private func table(_ team: HubDetailsFixtures.Team, pageWidth: CGFloat, showsMore: @escaping (Int) -> Bool) -> some View {
        let rows = team.details.rows
        let needs = HubDetailsNeeds(rows: rows, titles: (model: "Model", reportsTo: "Reports to", action: "Open terminal"))
        let layout = HubDetailsColumns.layout(pageWidth: pageWidth, needs: needs)
        return VStack(spacing: 0) {
            HubDetailsHeaderRow(columns: layout.columns)
            ForEach(Array(rows.enumerated()), id: \.element.id) { place, row in
                HubDetailsRowContent(
                    row: row, columns: layout.columns, link: team.link, waits: team.waits,
                    showsSeparator: row.id != rows.last?.id, showsMore: showsMore(place),
                    actions: HubDetailsRowActions(openTerminal: {})
                )
            }
        }
        .padding(.horizontal, layout.margin)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 20)
        .background(Color.traceCanvas)
    }

    /// Draws a page after scrolling its content down, which ``ViewRenderer`` has no way to ask for.
    /// - Parameter offset: How far down, in points; past the end stops at the end.
    private func writeScrolled(_ view: some View, _ name: String, by offset: CGFloat, size: CGSize = CGSize(width: 880, height: 640)) throws {
        guard let directory = ViewRenderer.directory else { return }
        for scheme in [ColorScheme.dark, .light] {
            _ = NSApplication.shared
            let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, scheme))
            hosting.frame = CGRect(origin: .zero, size: size)
            hosting.appearance = appearance
            let window = NSWindow(contentRect: hosting.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = appearance
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if let scrollView = Self.scrollView(in: hosting), let document = scrollView.documentView {
                let furthest = max(0, document.frame.height - scrollView.contentView.bounds.height)
                scrollView.contentView.scroll(to: CGPoint(x: 0, y: min(offset, furthest)))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
            // The rows that scrolled into sight are built on the next turns of the run loop.
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            hosting.layoutSubtreeIfNeeded()
            let bitmap = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
            bitmap.size = size
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try #require(bitmap.representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent("details-\(name)-\(scheme == .dark ? "dark" : "light").png"))
        }
    }

    /// The first scroll view under a view, looking through every level.
    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView { return scrollView }
        for subview in view.subviews {
            if let found = scrollView(in: subview) { return found }
        }
        return nil
    }
}
