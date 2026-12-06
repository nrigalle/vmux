#if CMUX_TRACE_LAB
import AppKit
import CmuxControlSocket

/// The lab's build only (`CMUX_TRACE_LAB`), never a build a person uses: read-outs of the window
/// chrome the fork adds, so the lab can check placement and the menu bar without a person looking.
extension CmuxTraceRuntime {
    /// Where the title bar's two sidebar switches and the traffic lights sit in each main window
    /// (points, window coordinates, origin at the bottom left), the menu bar's titles with the
    /// kind of object each menu reports to, and the Usage menu's rows.
    func debugChrome() -> ControlCallResult {
        let windows = AppDelegate.shared?.mainWindowContexts.values.compactMap(\.window) ?? []
        let described: [CmuxControlSocket.JSONValue] = windows.map { window in
            var frames: [String: CmuxControlSocket.JSONValue] = [:]
            for view in Self.reportingViews(under: window.contentView?.superview) where view.keyPrefix.hasPrefix("titlebarControl_toggle") {
                frames[view.keyPrefix] = Self.json(view.convert(view.bounds, to: nil))
            }
            for (name, kind) in [("close", NSWindow.ButtonType.closeButton), ("zoom", .zoomButton)] {
                guard let button = window.standardWindowButton(kind) else { continue }
                frames["trafficLight_\(name)"] = Self.json(button.convert(button.bounds, to: nil))
            }
            return .object([
                "window_number": .int(Int64(window.windowNumber)),
                "width": .double(Double(window.frame.width)),
                "height": .double(Double(window.frame.height)),
                "frames": .object(frames),
            ])
        }
        let bar = NSApp.mainMenu?.items ?? []
        let usage = bar.first { $0.title == CmuxUsageMenu.title }?.submenu
        return .ok(.object([
            "windows": .array(described),
            "menu_bar": .array(bar.map { item in
                .object([
                    "title": .string(item.title),
                    "delegate": .string(item.submenu?.delegate.map { String(describing: type(of: $0)) } ?? "none"),
                ])
            }),
            "usage_rows": .array((usage?.items ?? []).map { row in
                .object([
                    "title": .string(row.isSeparatorItem ? "(separator)" : row.title),
                    "has_view": .bool(row.view != nil),
                    "enabled": .bool(row.isEnabled),
                ])
            }),
            "usage_menu": .object((usageMenu?.debugState ?? [:]).mapValues { CmuxControlSocket.JSONValue.string($0) }),
        ]))
    }

    /// Writes a PNG of the chrome of the main window numbered `window_number`, or of the Usage
    /// card (`target: "usage_card"`), to `path`. Terminals draw through Metal and come out blank.
    ///
    /// The picture is never another window's: a number that is no main window's is refused, and
    /// so is a window's picture asked without a number.
    func debugSnapshot(_ params: [String: Any]) -> ControlCallResult {
        guard let path = params["path"] as? String, !path.isEmpty else {
            return .err(code: "invalid_params", message: "trace.debug.snapshot needs a path.", data: nil)
        }
        let view: NSView?
        if params["target"] as? String == "usage_card" {
            view = usageMenu?.cardView
        } else {
            guard let number = params["window_number"] as? Int else {
                return .err(code: "invalid_params", message: "trace.debug.snapshot needs window_number for a window's picture.", data: nil)
            }
            let windows = AppDelegate.shared?.mainWindowContexts.values.compactMap(\.window) ?? []
            guard let window = windows.first(where: { $0.windowNumber == number }) else {
                return .err(code: "not_found", message: "No main window has the number \(number).", data: nil)
            }
            view = window.contentView?.superview
        }
        guard let view, view.bounds.width > 0, view.bounds.height > 0,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return .err(code: "not_found", message: "Nothing to draw.", data: nil)
        }
        // The card's text is drawn in the appearance's label colors: give it the ground a menu
        // or a window would, or it reads white on nothing.
        if let context = NSGraphicsContext(bitmapImageRep: bitmap) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                NSRect(origin: .zero, size: view.bounds.size).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            return .err(code: "internal", message: "Could not encode the picture.", data: nil)
        }
        do {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch {
            return .err(code: "internal", message: error.localizedDescription, data: nil)
        }
        return .ok(.object([
            "path": .string(path),
            "pixels_wide": .int(Int64(bitmap.pixelsWide)),
            "pixels_high": .int(Int64(bitmap.pixelsHigh)),
        ]))
    }

    /// Every geometry marker the title bar's buttons carry, anywhere under `root`.
    private static func reportingViews(under root: NSView?) -> [TitlebarChromeGeometryReportingView] {
        guard let root else { return [] }
        var found: [TitlebarChromeGeometryReportingView] = []
        var pending = [root]
        while let view = pending.popLast() {
            if let marker = view as? TitlebarChromeGeometryReportingView { found.append(marker) }
            pending.append(contentsOf: view.subviews)
        }
        return found
    }

    private static func json(_ rect: NSRect) -> CmuxControlSocket.JSONValue {
        .object([
            "x": .double(Double(rect.minX)),
            "y": .double(Double(rect.minY)),
            "width": .double(Double(rect.width)),
            "height": .double(Double(rect.height)),
        ])
    }
}
#endif
