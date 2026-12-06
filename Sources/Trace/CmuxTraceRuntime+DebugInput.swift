#if CMUX_TRACE_LAB
import AppKit
import CmuxBrowser
import CmuxControlSocket
import Foundation

/// The lab's build only: lets the lab act on a window's Trace pages without a pointer and
/// without bringing the app forward. It reads what a window tells assistive apps (labels,
/// roles, frames), presses a control by its label, clicks or moves the pointer at a point,
/// presses a key, says who has the keyboard, and sets this app's appearance or a window's size.
///
/// Nothing here activates the app or orders a window to the front: events go straight to the
/// window's views, so whatever the person works in keeps the screen and the keyboard.
///
/// SwiftUI builds what it tells assistive apps only while one is running, so the Trace layer
/// is told so first: `trace.debug.controls {on: true}` (the adapter's `labReadsControls`).
/// Measured on macOS 26 in a window never shown: without it a hosting view has no element;
/// with it a button is found by its label and pressing it runs its action. What sits in a
/// scroll view stays out of reach that way: it is clicked instead (`trace.debug.click`).
extension CmuxTraceRuntime {
    /// Answers the lab's input methods; nil for any other method. The window a call is about
    /// is settled first, so no method can fall back on another one.
    func debugInput(method: String, params: [String: Any]) -> ControlCallResult? {
        guard Self.debugInputMethods.contains(method) else { return nil }
        let main: NSWindow
        switch debugWindowTarget(params) {
        case let .window(found): main = found
        case let .refused(refusal): return refusal
        }
        if method == "trace.debug.sheet_snapshot" { return debugSheetSnapshot(params, of: main) }
        // A sheet is a window of its own, attached to the main one: `sheet: true` sends the
        // call there, and fails when the window shows none.
        let window: NSWindow
        if params["sheet"] as? Bool == true {
            guard let sheet = main.attachedSheet else {
                return .err(code: "not_found", message: "The window shows no sheet.", data: nil)
            }
            window = sheet
        } else {
            window = main
        }
        switch method {
        case "trace.debug.controls": return debugControls(params, in: window)
        case "trace.debug.elements": return debugElements(params, in: window)
        case "trace.debug.press": return debugPress(params, in: window)
        case "trace.debug.click": return debugPointer(params, in: window, isClick: true)
        case "trace.debug.hover": return debugPointer(params, in: window, isClick: false)
        case "trace.debug.key": return debugKey(params, in: window)
        case "trace.debug.responder": return debugResponder(in: window)
        case "trace.debug.appearance": return debugAppearance(params)
        case "trace.debug.resize": return debugResize(params, in: window)
        default: return nil
        }
    }

    /// The methods ``debugInput(method:params:)`` answers.
    private static let debugInputMethods: Set<String> = [
        "trace.debug.controls", "trace.debug.elements", "trace.debug.press", "trace.debug.click", "trace.debug.hover",
        "trace.debug.key", "trace.debug.responder", "trace.debug.appearance", "trace.debug.resize", "trace.debug.sheet_snapshot",
    ]

    /// `trace.debug.sheet_snapshot`: writes a PNG of the sheet a main window shows to `path`.
    /// The window's own snapshot does not hold it: a sheet is another window.
    private func debugSheetSnapshot(_ params: [String: Any], of main: NSWindow) -> ControlCallResult {
        guard let path = params["path"] as? String, !path.isEmpty else {
            return .err(code: "invalid_params", message: "trace.debug.sheet_snapshot needs a path.", data: nil)
        }
        guard let sheet = main.attachedSheet, let view = sheet.contentView?.superview ?? sheet.contentView,
              view.bounds.width > 0, view.bounds.height > 0,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return .err(code: "not_found", message: "The window shows no sheet.", data: nil)
        }
        // The sheet's own ground first, or its text reads white on nothing.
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
            try data.write(to: URL(fileURLWithPath: path))
        } catch {
            return .err(code: "internal", message: "Could not write the picture.", data: nil)
        }
        return .ok(.object([
            "path": .string(path), "pixels_wide": .int(Int64(bitmap.pixelsWide)), "pixels_high": .int(Int64(bitmap.pixelsHigh)),
            "width": .double(Double(view.bounds.width)), "height": .double(Double(view.bounds.height)),
        ]))
    }

    /// Which main window a lab call is about.
    enum DebugWindowTarget {
        case window(NSWindow)
        /// The call names no window it may act on; the answer says why.
        case refused(ControlCallResult)
    }

    /// The main window a lab call is about. `window_number` names it: a number that names no
    /// main window fails, and so does a value that is not a whole number, since a call must
    /// never be answered by another window than the one it was sent to. Without
    /// `window_number` the call is about the app's only main window, or, among several, the
    /// key one; with several and none of them key it fails too: nothing says which was meant.
    func debugWindowTarget(_ params: [String: Any]) -> DebugWindowTarget {
        let windows = (AppDelegate.shared?.mainWindowContexts.values.compactMap(\.window) ?? []).sorted { $0.windowNumber < $1.windowNumber }
        let open = windows.isEmpty ? "none" : windows.map { String($0.windowNumber) }.joined(separator: ", ")
        if let given = params["window_number"] {
            guard let number = Self.debugWholeNumber(given) else {
                return .refused(.err(code: "invalid_params", message: "window_number must be a whole number.", data: nil))
            }
            guard let window = windows.first(where: { $0.windowNumber == number }) else {
                return .refused(.err(code: "not_found", message: "No main window has the number \(number) (open: \(open)).", data: nil))
            }
            return .window(window)
        }
        if windows.count == 1 { return .window(windows[0]) }
        if let key = windows.first(where: \.isKeyWindow) { return .window(key) }
        guard !windows.isEmpty else {
            return .refused(.err(code: "not_found", message: "No main window.", data: nil))
        }
        return .refused(.err(code: "invalid_params", message: "Several windows are open and none is the key one: say which with window_number (\(open)).", data: nil))
    }

    /// A whole number of a call's parameters, whichever way JSON carried it; nil for anything
    /// else. A boolean is not a number here, though JSON's `true` can be read as 1.
    private static func debugWholeNumber(_ value: Any) -> Int? {
        guard CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID() else { return nil }
        if let number = value as? Int { return number }
        if let number = value as? Double, number == number.rounded(), abs(number) < 1e15 { return Int(number) }
        return nil
    }

    // MARK: What the window says

    /// `trace.debug.controls`: with `on` true, has the Trace layer of a window build what it
    /// tells assistive apps, so `trace.debug.elements` and `trace.debug.press` find its
    /// controls; with false, back to normal. The change shows one moment later.
    private func debugControls(_ params: [String: Any], in window: NSWindow) -> ControlCallResult {
        guard let adapter = adapter(forWindowNumber: window.windowNumber) else {
            return .err(code: "not_found", message: "This window has no Trace layer.", data: nil)
        }
        if let isOn = params["on"] as? Bool { adapter.labReadsControls = isOn }
        return .ok(.object(["on": .bool(adapter.labReadsControls)]))
    }

    /// One thing a window tells assistive apps about.
    private struct DebugElement {
        let object: AnyObject
        let depth: Int
        let role: String
        let label: String
        let value: String
        /// In points, from the top left of the window's frame: the coordinates of a snapshot
        /// divided by its scale, and the ones `trace.debug.click` takes.
        let frame: NSRect
    }

    /// Every element of a window that says something or can be acted on, in reading order:
    /// what each element names as its children, plus a view's own subviews, since a plain
    /// view names none. SwiftUI's elements answer these questions without declaring the
    /// protocol, so every element is asked as a plain object.
    /// - Parameter limit: Most elements walked, a guard against a tree that never ends.
    private func debugElements(of window: NSWindow, limit: Int = 6_000) -> [DebugElement] {
        guard let root = window.contentView, let frameView = root.superview else { return [] }
        var found: [DebugElement] = []
        var seen: Set<ObjectIdentifier> = []
        var walked = 0
        var pending: [(object: AnyObject, depth: Int)] = [(frameView, 0)]
        while let (element, depth) = pending.popLast(), walked < limit {
            guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
            walked += 1
            let role = (element.accessibilityRole?() as NSAccessibility.Role?)?.rawValue ?? ""
            let texts: [String?] = [element.accessibilityLabel?() as String?, element.accessibilityTitle?() as String?, element.accessibilityHelp?() as String?]
            let label = texts.compactMap { $0 }.first { !$0.isEmpty } ?? ""
            let rawValue: Any? = element.accessibilityValue?()
            let value = (rawValue as? String) ?? (rawValue as? NSNumber)?.stringValue ?? ""
            if !label.isEmpty || !value.isEmpty || role == NSAccessibility.Role.button.rawValue || role == NSAccessibility.Role.textField.rawValue {
                // Screen coordinates, origin at the bottom left, turned into the snapshot's.
                let inWindow = window.convertFromScreen((element.accessibilityFrame?() as NSRect?) ?? .zero)
                let frame = NSRect(x: inWindow.minX, y: frameView.bounds.height - inWindow.maxY, width: inWindow.width, height: inWindow.height)
                found.append(DebugElement(object: element, depth: depth, role: role, label: label, value: String(value.prefix(200)), frame: frame))
            }
            var children: [AnyObject] = ((element.accessibilityChildren?() as [Any]?) ?? []).map { $0 as AnyObject }
            if let view = element as? NSView {
                children += view.subviews.filter { subview in !children.contains { $0 === subview } }
            }
            // Pushed last first, so the walk reads the children in their own order.
            for child in children.reversed() where depth < 80 {
                pending.append((child, depth + 1))
            }
        }
        return found
    }

    /// `trace.debug.elements`: what a window says, one line per element (role, label, value,
    /// frame). `contains` keeps the elements whose label or value holds that text; `x`, `y`,
    /// `width`, `height` keep the ones inside that part of the window (points from the top
    /// left, as in a snapshot divided by its scale).
    private func debugElements(_ params: [String: Any], in window: NSWindow) -> ControlCallResult {
        var elements = debugElements(of: window)
        if let text = params["contains"] as? String, !text.isEmpty {
            elements = elements.filter { $0.label.localizedCaseInsensitiveContains(text) || $0.value.localizedCaseInsensitiveContains(text) }
        }
        if let x = Self.debugNumber(params["x"]), let y = Self.debugNumber(params["y"]),
           let width = Self.debugNumber(params["width"]), let height = Self.debugNumber(params["height"]) {
            let area = NSRect(x: x, y: y, width: width, height: height)
            elements = elements.filter { area.contains(NSPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        }
        let lines: [CmuxControlSocket.JSONValue] = elements.map { element in
            let frame = element.frame
            let place = "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
            return .string("\(String(repeating: " ", count: min(element.depth, 12)))\(element.role) | \(element.label) | \(element.value) | \(place)")
        }
        return .ok(.object(["count": .int(Int64(lines.count)), "elements": .array(lines)]))
    }

    /// `trace.debug.press`: presses the control a window names `label`, or whose name starts
    /// with `starts_with` (the `index`-th one when several match, from 0; `role` keeps one
    /// kind, as "AXButton"), the way an assistive app would: its action runs, no pointer
    /// moves, no window comes forward. Menus are never opened this way: a menu would wait
    /// for a click the lab cannot give.
    private func debugPress(_ params: [String: Any], in window: NSWindow) -> ControlCallResult {
        let label = params["label"] as? String
        let start = params["starts_with"] as? String
        guard !(label ?? start ?? "").isEmpty else {
            return .err(code: "invalid_params", message: "trace.debug.press needs a label or a starts_with.", data: nil)
        }
        let role = params["role"] as? String
        let matches = debugElements(of: window).filter { element in
            guard role == nil || element.role == role else { return false }
            if let label { return element.label == label }
            return element.label.hasPrefix(start ?? "")
        }
        let index = params["index"] as? Int ?? 0
        guard matches.indices.contains(index) else {
            return .err(code: "not_found", message: "No control matches (\(matches.count) found).", data: nil)
        }
        let element = matches[index]
        guard element.role != NSAccessibility.Role.menuButton.rawValue, element.role != NSAccessibility.Role.popUpButton.rawValue else {
            return .err(code: "refused", message: "A menu is not opened from the lab.", data: nil)
        }
        let done = (element.object.accessibilityPerformPress?() as Bool?) ?? false
        return .ok(.object([
            "pressed": .bool(done),
            "role": .string(element.role),
            "label": .string(element.label),
            "matches": .int(Int64(matches.count)),
        ]))
    }

    // MARK: Pointer and keys

    /// `trace.debug.click` and `trace.debug.hover`: a click, or a move of the pointer, at
    /// `x`, `y` (points from the top left of the window's frame, as in a snapshot divided by
    /// its scale). No window comes forward and the real pointer does not move. `button:
    /// "right"` clicks the other button.
    ///
    /// A click travels as a real one does: the press goes through the window, which finds the
    /// view under the point itself, and the release waits in the app's queue, so a view that
    /// follows the pointer until it is released finds it at once. Measured on macOS 26 in a
    /// window that is not key, of an app that is not active: a SwiftUI button takes such a
    /// click, also inside a scroll view, and nothing asks to bring the app or the window
    /// forward. `via: "view"` hands both events to the view under the point instead, which
    /// SwiftUI ignores. Never click a control that opens a menu: the menu would wait for a
    /// pointer the lab does not have.
    ///
    /// A move does nothing to SwiftUI's hover in a window that is not key (measured), so
    /// what shows on hover cannot be seen from the lab.
    private func debugPointer(_ params: [String: Any], in window: NSWindow, isClick: Bool) -> ControlCallResult {
        guard let frameView = window.contentView?.superview,
              let x = Self.debugNumber(params["x"]), let y = Self.debugNumber(params["y"]) else {
            return .err(code: "invalid_params", message: "trace.debug.click and trace.debug.hover need x and y.", data: nil)
        }
        // Window coordinates have their origin at the bottom left of the frame.
        let point = NSPoint(x: x, y: frameView.bounds.height - y)
        guard let target = frameView.hitTest(frameView.convert(point, from: nil)) else {
            return .err(code: "not_found", message: "No view at that point.", data: nil)
        }
        let isRight = params["button"] as? String == "right"
        func event(_ type: NSEvent.EventType, clicks: Int) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: clicks > 0 ? 1 : 0
            )
        }
        if isClick {
            guard let down = event(isRight ? .rightMouseDown : .leftMouseDown, clicks: 1),
                  let up = event(isRight ? .rightMouseUp : .leftMouseUp, clicks: 1) else {
                return .err(code: "internal", message: "Could not make the events.", data: nil)
            }
            if params["via"] as? String == "view" {
                if isRight {
                    target.rightMouseDown(with: down)
                    target.rightMouseUp(with: up)
                } else {
                    target.mouseDown(with: down)
                    target.mouseUp(with: up)
                }
            } else {
                NSApp.postEvent(up, atStart: false)
                window.sendEvent(down)
            }
        } else {
            guard let moved = event(.mouseMoved, clicks: 0) else {
                return .err(code: "internal", message: "Could not make the event.", data: nil)
            }
            target.mouseMoved(with: moved)
        }
        return .ok(.object([
            "view": .string(String(describing: type(of: target))),
            "app_is_active": .bool(NSApp.isActive),
            "window_is_key": .bool(window.isKeyWindow),
        ]))
    }

    /// `trace.debug.key`: presses `key` ("escape", "return", "a", "cmd+w"…) in a window, sent
    /// to whoever has the keyboard there, as a key the person pressed would be. `text` types
    /// each of its characters instead.
    private func debugKey(_ params: [String: Any], in window: NSWindow) -> ControlCallResult {
        var specifications: [SyntheticKeySpecification] = []
        if let key = params["key"] as? String, let specification = SyntheticKeyEventFactory.parseShortcutCombo(key) {
            specifications = [specification]
        } else if let text = params["text"] as? String {
            specifications = text.compactMap(SyntheticKeyEventFactory.specification(forASCIICharacter:))
        }
        guard !specifications.isEmpty else {
            return .err(code: "invalid_params", message: "trace.debug.key needs a key or a text.", data: nil)
        }
        let before = Self.debugDescription(of: window.firstResponder)
        for specification in specifications {
            guard let event = SyntheticKeyEventFactory.keyEvent(
                specification: specification, keyDown: true, timestamp: ProcessInfo.processInfo.systemUptime,
                characters: specification.characters
            ) else { continue }
            // Straight to the window: the app's own sending would look for the key window of
            // an app that is not in front.
            window.sendEvent(event)
        }
        return .ok(.object([
            "keys": .int(Int64(specifications.count)),
            "responder_before": .string(before),
            "responder_after": .string(Self.debugDescription(of: window.firstResponder)),
        ]))
    }

    /// `trace.debug.responder`: who has the keyboard in a window: the view's kind, the terminal
    /// when it is one.
    private func debugResponder(in window: NSWindow) -> ControlCallResult {
        let responder = window.firstResponder
        let terminal = (responder as? GhosttyNSView)?.terminalSurface?.id
        return .ok(.object([
            "responder": .string(Self.debugDescription(of: responder)),
            "terminal": .string(terminal?.uuidString ?? "none"),
            "window_is_key": .bool(window.isKeyWindow),
            "app_is_active": .bool(NSApp.isActive),
            "window_number": .int(Int64(window.windowNumber)),
        ]))
    }

    /// `trace.debug.appearance`: draws this app in `mode` ("light", "dark", or "system" for the
    /// Mac's own) until it quits, without touching the Mac's setting or the app's saved choice.
    private func debugAppearance(_ params: [String: Any]) -> ControlCallResult {
        switch params["mode"] as? String {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "system": NSApp.appearance = nil
        default: return .err(code: "invalid_params", message: "trace.debug.appearance needs mode: light, dark or system.", data: nil)
        }
        return .ok(.object(["appearance": .string(NSApp.effectiveAppearance.name.rawValue)]))
    }

    /// `trace.debug.resize`: gives a window `width` and `height` in points (either may be left
    /// out), its top left corner staying where it is. Answers the size it had, to put it back.
    private func debugResize(_ params: [String: Any], in window: NSWindow) -> ControlCallResult {
        let before = window.frame
        var frame = before
        if let width = Self.debugNumber(params["width"]) { frame.size.width = width }
        if let height = Self.debugNumber(params["height"]) { frame.size.height = height }
        frame.origin.y = before.maxY - frame.height
        if frame != before { window.setFrame(frame, display: true) }
        return .ok(.object([
            "width_before": .double(Double(before.width)),
            "height_before": .double(Double(before.height)),
            "width": .double(Double(window.frame.width)),
            "height": .double(Double(window.frame.height)),
        ]))
    }

    /// A responder's kind, in a word.
    private static func debugDescription(of responder: NSResponder?) -> String {
        responder.map { String(describing: type(of: $0)) } ?? "none"
    }

    /// A number of a call's parameters, whichever way JSON carried it.
    private static func debugNumber(_ value: Any?) -> Double? {
        (value as? Double) ?? (value as? Int).map(Double.init) ?? (value as? NSNumber)?.doubleValue
    }
}
#endif
