import AppKit

/// Shows why a "New Column" or "New Row" was refused, over the window's
/// content and above the terminal portals, then fades it out. It never takes
/// the keyboard or the mouse, and VoiceOver reads it once.
@MainActor
enum WholeSplitRefusalNotice {
    /// How long the notice stays before it fades, in seconds.
    static let displayDuration: TimeInterval = 2.6

    private static var badge: FileDropHintBadgeView?
    private static var generation = 0

    /// Shows `message` centered over `window`'s content. Without a window only
    /// the accessibility announcement is made.
    static func present(_ message: String, in window: NSWindow?) {
        announce(message)
        guard let window,
              let content = window.contentView,
              let host = content.superview else { return }
        let view = badge ?? FileDropHintBadgeView(frame: .zero)
        badge = view
        if view.superview !== host {
            view.removeFromSuperview()
            host.addSubview(view, positioned: .above, relativeTo: nil)
        } else if host.subviews.last !== view {
            host.addSubview(view, positioned: .above, relativeTo: nil)
        }
        let contentBounds = host.convert(content.bounds, from: content)
        view.show(text: message, centeredIn: contentBounds, clippedTo: contentBounds, warning: true)

        generation &+= 1
        let shown = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + displayDuration) {
            MainActor.assumeIsolated {
                guard generation == shown else { return }
                badge?.hide()
            }
        }
    }

    private static func announce(_ message: String) {
        guard let application = NSApp else { return }
        NSAccessibility.post(
            element: application,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }
}
