internal import AppKit
import SwiftUI

/// Holds the keyboard for a page, so that nothing the person types while the page shows goes to
/// a terminal: laid behind the page, it takes the keyboard, drops what is typed and gives Escape
/// to the page.
///
/// A view of AppKit and not a focus of SwiftUI, because the app decides by views. It gives the
/// keyboard back to a terminal when a view inside the hub's frame had it and nobody has it one
/// turn of the main queue later, so a page of the hub must put a view of its own in the field's
/// place at once. And a terminal the app asks to take the keyboard (it does so at any time,
/// before Control-D for one) takes it from anything but a text editor, so the view is one: a
/// text view that shows nothing and edits nothing.
struct HubKeyboardHolder: NSViewRepresentable {
    /// Whether the page holds the keyboard. The view takes it when this turns true, and each
    /// time it enters a window while it is true: each time the page shows.
    let holds: Bool
    /// Whether the page also takes the keyboard back from nobody and from a view it covers: for
    /// a page over the terminals, which must never be typed into unseen. A view beside the page
    /// (the hub's field) and a view of the page itself (a text being selected) keep it.
    var takesBack = false
    /// Tells whether the keyboard is with the page, each time that changes: with this view, or
    /// with a view in front of it.
    var changed: @MainActor (Bool) -> Void = { _ in }
    /// Escape was pressed while this view had the keyboard.
    let escape: @MainActor () -> Void

    func makeNSView(context: Context) -> HubKeyboardHolderView {
        let view = HubKeyboardHolderView(frame: .zero)
        view.showNothing()
        update(view)
        return view
    }

    func updateNSView(_ view: HubKeyboardHolderView, context: Context) {
        update(view)
    }

    private func update(_ view: HubKeyboardHolderView) {
        view.escape = escape
        view.changed = changed
        view.takesBack = takesBack
        view.holds = holds
    }
}

/// The view behind a page that has the keyboard for it. It draws nothing and takes no click.
///
/// A text view only so that the app's terminals leave it the keyboard, as they do for any text
/// editor: it holds no text, and nothing can be typed or selected in it.
final class HubKeyboardHolderView: NSTextView {
    /// Times a page takes the keyboard back while it stays in its window. A bound, so that two
    /// views that both want the keyboard never pass it back and forth without end.
    static let takeBackLimit = 8
    /// How long nobody may have the keyboard before a page takes it back, in seconds. Not at
    /// once: while a field takes the keyboard it passes through the window for an instant, and
    /// a page that took it then would take it from the field.
    static let nobodyPatience: TimeInterval = 0.1

    var escape: @MainActor () -> Void = {}
    var changed: @MainActor (Bool) -> Void = { _ in }
    var takesBack = false
    /// Whether the page holds the keyboard. Turning true takes it.
    var holds = false {
        didSet {
            guard holds, !oldValue else { return }
            owesTake = true
            takeWhenPlaced()
        }
    }

    private var observation: NSKeyValueObservation?
    /// Whether the view still has to take the keyboard for the page that just showed: once
    /// per showing, and not again when the page is merely resized.
    private var owesTake = false
    /// Whether the keyboard was with the page when it last changed hands.
    private var isWithPage = false
    private var takeBacks = 0

    /// Makes the text view an empty, unseen one: no ground, no text to edit or select, nothing
    /// for assistive apps to stop on.
    func showNothing() {
        isEditable = false
        isSelectable = false
        drawsBackground = false
        isVerticallyResizable = false
        isHorizontallyResizable = false
        setAccessibilityElement(false)
    }

    override var acceptsFirstResponder: Bool { holds }

    /// Clicks belong to the page in front.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// So does the pointer: a text view would show its own over the page.
    override func resetCursorRects() {}

    override func cursorUpdate(with event: NSEvent) {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observation = nil
        takeBacks = 0
        isWithPage = false
        // Out of its window the view has nothing to do: AppKit hands the keyboard of a view
        // that leaves to the window itself, which the app reads as nobody having it.
        guard let window else { return }
        // The keyboard changes hands on the main thread only.
        observation = window.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.keyboardChangedHands() }
        }
        owesTake = holds
        takeWhenPlaced()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        takeWhenPlaced()
    }

    /// Takes the keyboard once the view is in a window and has its place there. Not before:
    /// the app tells a view of the hub by where it sits, and a view not laid out yet sits
    /// nowhere.
    private func takeWhenPlaced() {
        guard holds, owesTake, let window, !bounds.isEmpty else { return }
        owesTake = false
        if window.firstResponder !== self { window.makeFirstResponder(self) }
    }

    override func becomeFirstResponder() -> Bool {
        holds
    }

    /// What is typed while the page holds the keyboard is dropped, without a sound. Escape goes
    /// to the page; Tab moves on to the page's own controls, where the Mac is set to reach
    /// controls with the keyboard.
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case Self.escapeKeyCode:
            escape()
        case Self.tabKeyCode:
            if event.modifierFlags.contains(.shift) {
                window?.selectPreviousKeyView(self)
            } else {
                window?.selectNextKeyView(self)
            }
        default:
            break
        }
    }

    override func cancelOperation(_ sender: Any?) {
        escape()
    }

    /// Key codes that are the same on every Mac keyboard.
    private static let escapeKeyCode: UInt16 = 53
    private static let tabKeyCode: UInt16 = 48

    // MARK: Who has the keyboard

    /// Notes whether the keyboard is still with the page, and takes it back when the page asks
    /// for that and nobody, or a view it covers, has it.
    private func keyboardChangedHands() {
        guard let window else { return }
        let holder = window.firstResponder
        let isHere = isWithPage(holder)
        if isHere != isWithPage {
            isWithPage = isHere
            changed(isHere)
        }
        guard holds, takesBack, !isHere, isNobody(holder) || isCovered(holder) else { return }
        // From a terminal on the next turn, the keyboard is changing hands right now; from
        // nobody a moment later, when no field is in the middle of taking it.
        if isCovered(holder) {
            DispatchQueue.main.async { [weak self] in self?.takeBackIfStillAway() }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.nobodyPatience) { [weak self] in self?.takeBackIfStillAway() }
        }
    }

    /// Takes the keyboard back when nobody, or a view the page covers, still has it. Looked at
    /// again here, so one asked for twice does nothing the second time.
    private func takeBackIfStillAway() {
        guard holds, takeBacks < Self.takeBackLimit, let window else { return }
        let holder = window.firstResponder
        guard holder !== self, isNobody(holder) || isCovered(holder) else { return }
        takeBacks += 1
        window.makeFirstResponder(self)
    }

    /// Whether the keyboard is with the page: with this view, or with a view of the same
    /// SwiftUI tree that sits in front of it (a text of the page being selected).
    private func isWithPage(_ holder: NSResponder?) -> Bool {
        if holder === self { return true }
        guard let view = holder as? NSView, view.window === window, isInOwnTree(view) else { return false }
        return isOverThisView(view)
    }

    /// Whether nobody has the keyboard: the window holds it itself, or a view that left the
    /// window still does.
    private func isNobody(_ holder: NSResponder?) -> Bool {
        guard let holder, holder !== window else { return true }
        guard let view = holder as? NSView else { return false }
        return view.window !== window
    }

    /// Whether the keyboard is with a view the page covers: one that sits where the page is
    /// and belongs to another tree of views, as the terminals do (the app hosts them beside
    /// its SwiftUI tree, not inside it). Never a text editor: a field that has the keyboard
    /// keeps it, by the app's own rule.
    private func isCovered(_ holder: NSResponder?) -> Bool {
        guard let view = holder as? NSView, view !== self, !(view is NSText), view.window === window, !isInOwnTree(view) else { return false }
        return isOverThisView(view)
    }

    /// Whether a view's middle sits inside this view's frame, in the window.
    private func isOverThisView(_ view: NSView) -> Bool {
        let frame = view.convert(view.bounds, to: nil)
        return convert(bounds, to: nil).contains(NSPoint(x: frame.midX, y: frame.midY))
    }

    /// Whether a view belongs to the SwiftUI tree this view is part of: it descends from the
    /// same hosting view.
    private func isInOwnTree(_ view: NSView) -> Bool {
        guard let host = hostingView else { return false }
        return view === host || view.isDescendant(of: host)
    }

    /// The view that hosts the SwiftUI tree this view is part of: its outermost ancestor that
    /// is a hosting view, nil outside SwiftUI.
    private var hostingView: NSView? {
        var host: NSView?
        var current = superview
        while let view = current {
            if Self.isHostingView(view) { host = view }
            current = view.superview
        }
        return host
    }

    /// Whether a view is one of SwiftUI's hosting views, or of a class made from one. Told by
    /// name: the hosting view is a different class for each content it holds.
    private static func isHostingView(_ view: NSView) -> Bool {
        var kind: AnyClass? = type(of: view)
        while let current = kind {
            if NSStringFromClass(current).contains("NSHostingView") { return true }
            kind = current.superclass()
        }
        return false
    }
}
