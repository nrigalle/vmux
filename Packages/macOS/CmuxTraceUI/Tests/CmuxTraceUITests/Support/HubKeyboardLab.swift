import AppKit
import SwiftUI
@testable import CmuxTraceUI

/// A stand-in for a terminal: a view of AppKit beside the SwiftUI tree, where the app hosts its
/// terminals, that keeps what is typed into it.
final class StandInTerminal: NSView {
    private(set) var typed = ""
    /// Whether it takes the keyboard again each time it loses it, as a view that insists would.
    var insists = false
    /// How many times it took the keyboard again.
    private(set) var takeBacks = 0

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        typed += event.characters ?? ""
    }

    override func resignFirstResponder() -> Bool {
        if insists {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, window.firstResponder !== self else { return }
                self.takeBacks += 1
                window.makeFirstResponder(self)
            }
        }
        return true
    }
}

/// The app's rule for the hub's keyboard, as `Sources/Trace/CmuxHubKeyboard.swift` has it since
/// the closing pass of 5 Oct 2026, so that what the hub does with the keyboard is tested against
/// it. Whoever changes that file changes this copy with it.
///
/// It follows who has the keyboard in the window. When a view inside the hub's frame had it and
/// nobody has it one turn of the main queue later, the terminal gets it; so it does when the
/// team's Details page closes and when the hub is hidden. Never while a page covers the
/// terminals, never in a window that is not the key one, and a text editor that has the
/// keyboard keeps it (the terminal's own rule). For that last reason a view of the hub that has
/// the keyboard lets go of it when a terminal is asked for (``terminalOpened()``).
@MainActor
final class AppKeyboardRule {
    private weak var window: NSWindow?
    private let terminal: NSView
    /// The view behind the hub, there while the hub shows: its frame is the hub's.
    weak var hub: NSView?
    /// Whether a page covers the terminals.
    var coversTerminals: () -> Bool = { false }
    /// Whether the window is the key one, the one the person is in: the app's rule acts there
    /// only (`NSWindow.isKeyWindow` in the app). A window that is never shown is never key, so
    /// this says it is unless a test turns it off.
    var isKeyWindow: () -> Bool = { true }
    private var observation: NSKeyValueObservation?
    private var hubHasKeyboard = false
    private var isReturnPending = false
    /// How many times the keyboard was given back to the terminal.
    private(set) var returns = 0

    init(window: NSWindow, terminal: NSView) {
        self.window = window
        self.terminal = terminal
        observation = window.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.keyboardChangedHands() }
        }
    }

    /// The team's Details page closed: the terminal gets the keyboard once it is back.
    func detailsClosed() {
        DispatchQueue.main.async { [weak self] in self?.giveKeyboardToTerminal() }
    }

    /// The hub is no longer drawn: whatever of it held the keyboard is gone, and the terminal
    /// gets it. The app's layer around the hub says so when the hub stops showing.
    func hubHidden() {
        DispatchQueue.main.async { [weak self] in
            self?.hubHasKeyboard = false
            self?.giveKeyboardToTerminal()
        }
    }

    /// The person asked for the terminal from the hub (Open terminal): a view of the hub that
    /// has the keyboard lets go of it, then the app asks the terminal to take it. Without the
    /// first half the terminal would leave the keyboard where it is: the hub's field and the
    /// view a page holds the keyboard with are text editors.
    func terminalOpened() {
        if let window, isInHub(window.firstResponder) {
            hubHasKeyboard = false
            window.makeFirstResponder(nil)
        }
        terminalEnsuresFocus()
    }

    /// The app asks the focused terminal to take the keyboard, as it does at any time to keep
    /// keys going where the panes say (after a layout change, before Control-D): the terminal
    /// takes it from anything but a text editor (`shouldRespectForeignFirstResponder`), and
    /// not at all while a page covers it.
    func terminalEnsuresFocus() {
        guard let window, !coversTerminals(), !(window.firstResponder is NSText) else { return }
        window.makeFirstResponder(terminal)
    }

    private func keyboardChangedHands() {
        guard let window else { return }
        let holder = window.firstResponder
        if isInHub(holder) {
            hubHasKeyboard = true
        } else if isNobody(holder) {
            if hubHasKeyboard { returnKeyboardSoon() }
        } else {
            hubHasKeyboard = false
        }
    }

    private func returnKeyboardSoon() {
        guard !isReturnPending else { return }
        isReturnPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isReturnPending = false
            guard self.hubHasKeyboard, let window = self.window, self.isNobody(window.firstResponder) else { return }
            self.hubHasKeyboard = false
            self.giveKeyboardToTerminal()
        }
    }

    /// Asks the terminal to take the keyboard, by the app's own rule (``terminalEnsuresFocus()``),
    /// in the key window only. A terminal that already has it is given nothing.
    private func giveKeyboardToTerminal() {
        guard let window, !coversTerminals(), isKeyWindow(), !(window.firstResponder is NSText), window.firstResponder !== terminal else { return }
        returns += 1
        window.makeFirstResponder(terminal)
    }

    private func isInHub(_ holder: NSResponder?) -> Bool {
        guard let view = holder as? NSView, let hub, let window, view.window === window, hub.window === window else { return false }
        let frame = view.convert(view.bounds, to: nil)
        return hub.convert(hub.bounds, to: nil).contains(NSPoint(x: frame.midX, y: frame.midY))
    }

    private func isNobody(_ holder: NSResponder?) -> Bool {
        guard let window, let holder, holder !== window else { return true }
        guard let view = holder as? NSView else { return false }
        return view.window !== window
    }
}

/// Says where the hub is to the app's rule, as the app's own view behind the hub does.
struct HubAnchor: NSViewRepresentable {
    let rule: AppKeyboardRule

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.rule = rule
        return view
    }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.rule = rule
    }

    final class AnchorView: NSView {
        weak var rule: AppKeyboardRule?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { rule?.hub = self }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// A window that is never shown, laid out as the app lays its own: a SwiftUI tree for the hub
/// and the pages, and beside that tree a terminal, with the app's rule for the keyboard at
/// work. What the hub does with the keyboard is read from the window itself.
@MainActor
final class HubKeyboardLab {
    let window: NSWindow
    let terminal = StandInTerminal()
    let rule: AppKeyboardRule

    /// - Parameters:
    ///   - hubWidth: The room the hub takes at the right edge, in points: the terminal has
    ///     the rest.
    ///   - content: What the app's SwiftUI tree draws. The hub in it tells the rule where it
    ///     is with ``HubAnchor``.
    init<Content: View>(size: CGSize = CGSize(width: 1000, height: 600), hubWidth: CGFloat, @ViewBuilder content: (AppKeyboardRule) -> Content) {
        _ = NSApplication.shared
        let frame = CGRect(origin: .zero, size: size)
        window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        rule = AppKeyboardRule(window: window, terminal: terminal)
        let container = NSView(frame: frame)
        let hosting = NSHostingView(rootView: AnyView(content(rule).frame(width: size.width, height: size.height)))
        hosting.frame = frame
        // The terminal is no part of the SwiftUI tree: it lies beside it, where the hub is not.
        terminal.frame = CGRect(x: 0, y: 0, width: size.width - hubWidth, height: size.height)
        container.addSubview(hosting)
        container.addSubview(terminal)
        window.contentView = container
        hosting.layoutSubtreeIfNeeded()
    }

    /// Lets the window settle: the keyboard changes hands over a few turns of the main queue.
    ///
    /// It waits instead of turning the run loop itself: a test runs on the main queue, and
    /// nothing else that was put on that queue (the app's rule looks again "one turn later")
    /// runs until the test lets go of it. A window that is never shown lays nothing out by
    /// itself, so each turn ends with the layout a window on screen does before it draws.
    func settle(_ seconds: TimeInterval = 0.1) async {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            try? await Task.sleep(for: .milliseconds(10))
            window.contentView?.layoutSubtreeIfNeeded()
        } while Date() < end
    }

    /// Who has the keyboard.
    var keyboard: NSResponder? {
        window.firstResponder
    }

    /// Whether the keyboard is in a text field: a field is edited through the window's editor.
    var keyboardIsInAField: Bool {
        window.firstResponder is NSText && !(window.firstResponder is HubKeyboardHolderView)
    }

    /// Types characters to whoever has the keyboard. Only to a terminal, a field or a page
    /// that holds the keyboard: anything else would answer a letter with the system's beep,
    /// and what is typed there reaches no terminal anyway.
    func type(_ text: String) async {
        let holder = window.firstResponder
        guard holder is StandInTerminal || holder is NSText else { return }
        for character in text {
            key(String(character), code: 0)
        }
        await settle(0.05)
    }

    /// Presses Escape. Nothing when nobody has the keyboard: the window would beep.
    func pressEscape() async {
        key("\u{1B}", code: 53)
        await settle()
    }

    private func key(_ characters: String, code: UInt16) {
        guard let holder = window.firstResponder, holder !== window, let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code
        ) else { return }
        // The window is never key, so the key goes straight to who has the keyboard in it.
        holder.keyDown(with: event)
    }
}
