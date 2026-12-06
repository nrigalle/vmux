internal import AppKit
import SwiftUI

/// Hands the canvas the trackpad and wheel events over it: two-finger scrolling pans, pinching and
/// Command-scrolling zoom, a two-finger double tap toggles between fit and actual size.
///
/// A local event monitor sees the events before the views under the pointer, so panning works over
/// nodes too; events elsewhere in the window pass through untouched.
struct WorkflowCanvasEventCatcher: NSViewRepresentable {
    /// Pans by a delta in points.
    let pan: (CGSize) -> Void
    /// Zooms by a factor around a point of the canvas.
    let zoom: (CGFloat, CGPoint) -> Void
    /// Toggles fit and actual size around a point.
    let toggleFit: (CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.handlers = (pan, zoom, toggleFit)
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.handlers = (pan, zoom, toggleFit)
    }

    static func dismantleNSView(_ view: CatcherView, coordinator: ()) {
        view.stopMonitoring()
    }

    /// The transparent view whose bounds decide which events belong to the canvas.
    final class CatcherView: NSView {
        /// Lines per wheel notch of a mouse without precise scrolling, in points.
        private static let lineHeight: CGFloat = 16

        var handlers: ((CGSize) -> Void, (CGFloat, CGPoint) -> Void, (CGPoint) -> Void)?
        private var monitor: Any?

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .smartMagnify]) { [weak self] event in
                guard let self, self.handle(event) else { return event }
                return nil
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// Handles an event over the canvas; false leaves it to the window.
        private func handle(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, !isHiddenOrHasHiddenAncestor, let handlers else { return false }
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.contains(point) else { return false }
            switch event.type {
            case .magnify:
                handlers.1(1 + event.magnification, point)
            case .smartMagnify:
                handlers.2(point)
            case .scrollWheel:
                let precise = event.hasPreciseScrollingDeltas
                let dx = event.scrollingDeltaX * (precise ? 1 : Self.lineHeight)
                let dy = event.scrollingDeltaY * (precise ? 1 : Self.lineHeight)
                if event.modifierFlags.contains(.command) {
                    handlers.1(exp(dy / 200), point)
                } else {
                    handlers.0(CGSize(width: dx, height: dy))
                }
            default:
                return false
            }
            return true
        }
    }
}
