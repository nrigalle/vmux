import AppKit
import SwiftUI

/// Draws a view off screen to a PNG, so a design can be looked at and compared with its mock-up
/// without launching the app.
///
/// The view is hosted in a window that is never shown, which draws what `ImageRenderer` leaves
/// blank (scroll views, menus, text fields).
@MainActor
enum ViewRenderer {
    /// Where renders are written: the folder named by `TRACE_RENDER_DIR`, nil when it is not set.
    /// Render tests do nothing without it, so the ordinary test run writes no file.
    static var directory: URL? {
        ProcessInfo.processInfo.environment["TRACE_RENDER_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// The view as PNG data.
    /// - Parameters:
    ///   - size: The view's size in points.
    ///   - scheme: Light or dark appearance.
    ///   - scale: Pixels per point.
    static func png(of view: some View, size: CGSize, scheme: ColorScheme, scale: CGFloat = 2) -> Data? {
        _ = NSApplication.shared
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, scheme))
        hosting.frame = CGRect(origin: .zero, size: size)
        hosting.appearance = appearance
        let window = NSWindow(contentRect: hosting.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        // Lazy stacks and tasks settle on the next turns of the run loop.
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        hosting.layoutSubtreeIfNeeded()
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        bitmap.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        return bitmap.representation(using: .png, properties: [:])
    }

    /// Writes the view as `<name>.png` in ``directory``; nothing when no folder is set.
    /// - Returns: The file written, nil when none was.
    @discardableResult
    static func write(_ view: some View, named name: String, size: CGSize, scheme: ColorScheme) throws -> URL? {
        guard let directory, let data = png(of: view, size: size, scheme: scheme) else { return nil }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(name).png")
        try data.write(to: url)
        return url
    }
}
