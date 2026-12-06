import AppKit
import CmuxTrace
import Foundation
import SwiftUI
import Testing
@testable import CmuxTraceUI

// N17 (lab check 7): pointer clicks on the hub header did nothing while the window was not
// key, though the accessibility press worked. The app's window host takes a first click only
// over regions marked as title bar controls (`MainWindowHostingView.acceptsFirstMouse`); every
// other first click just activates the window. The hub header's controls were never marked.
// The hub now puts the host's marker behind each header control.

/// Records where each marker the hub placed sits in its window.
@MainActor
final class FirstClickRegions {
    var frames: [CGRect] = []
}

/// A marker that says where it was laid out, as the app's own region marker registers itself.
private struct FirstClickProbe: NSViewRepresentable {
    let regions: FirstClickRegions

    func makeNSView(context: Context) -> ProbeView {
        ProbeView(regions: regions)
    }

    func updateNSView(_ view: ProbeView, context: Context) {}

    final class ProbeView: NSView {
        let regions: FirstClickRegions

        init(regions: FirstClickRegions) {
            self.regions = regions
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            guard window != nil, bounds.width > 0 else { return }
            regions.frames.append(convert(bounds, to: nil))
        }
    }
}

@MainActor
struct HubFirstClickTests {
    /// Lays a view out in a window of that size; returns the window, top-left origin flipped.
    private func host(_ view: some View, size: CGSize) -> NSWindow {
        _ = NSApplication.shared
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        // Hosted AppKit views are placed on the next turns of the run loop.
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        hosting.layoutSubtreeIfNeeded()
        return window
    }

    /// The team's header: New message, Details and More each carry the marker, in the header's
    /// band at the top.
    @Test func theHomeHeaderControlsTakeAFirstClick() throws {
        let window = try HubTestWindow()
        let link = try window.link(["CEO", "Infra"])
        let regions = FirstClickRegions()
        let hub = StartupHub(model: window.model, linkID: link.id, firstClickMarker: AnyView(FirstClickProbe(regions: regions))) { _ in }
        let size = CGSize(width: 420, height: 640)
        let shown = host(hub, size: size)
        defer { shown.close() }
        // AppKit's origin is at the bottom: the header's band is the top 56 pt.
        let inHeader = regions.frames.filter { $0.minY >= size.height - 56 }
        #expect(Set(inHeader.map { Int($0.minX) }).count >= 3)
    }

    /// The chevron that leads back carries the marker over its whole 28 pt square.
    @Test func theBackChevronTakesAFirstClick() {
        let regions = FirstClickRegions()
        let shown = host(
            HubBackButton(help: "Back", action: {}).environment(\.hubFirstClickMarker, AnyView(FirstClickProbe(regions: regions))),
            size: CGSize(width: 60, height: 60)
        )
        defer { shown.close() }
        let frame = regions.frames.last
        #expect(frame?.width == TraceMetrics.controlHeight && frame?.height == TraceMetrics.controlHeight)
    }

    /// Details' "Back to terminals" carries it too.
    @Test func detailsBackToTerminalsTakesAFirstClick() throws {
        let window = try HubTestWindow()
        let link = try window.link(["CEO", "Infra"])
        let regions = FirstClickRegions()
        let page = HubDetailsPage(model: window.model, linkID: link.id, focusTerminal: { _ in }, firstClickMarker: AnyView(FirstClickProbe(regions: regions)))
        let size = CGSize(width: 1_000, height: 600)
        let shown = host(page, size: size)
        defer { shown.close() }
        #expect(regions.frames.contains { $0.minY >= size.height - 140 && $0.maxX >= size.width - 80 })
    }
}
