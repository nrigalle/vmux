import AppKit
import CmuxFoundation
import SwiftUI

/// The hub's field for what the person writes: a native text view, one line tall while empty,
/// that grows with its text up to ``maxLines`` and then scrolls. Its prompt is drawn on the
/// caret's own line. Return sends; Shift-Return and Option-Return start a new line; while a
/// composition is open (accents, Japanese), Return finishes it and sends nothing.
///
/// SwiftUI's vertical text field drew its prompt and its caret on different lines and stood
/// three lines tall while empty in the app: this view draws both itself.
struct HubMessageField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    /// Most lines shown before the text scrolls.
    var maxLines = 6
    /// Whether the field takes the keyboard now.
    var takesKeyboard = false
    /// Tells the caller the field took the keyboard, so it does not take it again.
    var keyboardTaken: () -> Void = {}
    /// Tells the caller whether the field has the keyboard, each time that changes.
    var keyboardChanged: (Bool) -> Void = { _ in }
    /// Sends what is written.
    var submit: () -> Void = {}
    /// What Escape does here: nothing by default, never the system's list of words.
    var escape: () -> Void = {}

    /// The room between the text and the field's edge, in points: the text box of one line
    /// then stands ``HubComposer/controlSize`` points tall.
    static let horizontalInset: CGFloat = 12

    func makeCoordinator() -> Coordinator {
        Coordinator(field: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = HubMessageScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false

        let textView = HubMessageTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        // What an agent is sent stays as typed: no curly quotes, no long dashes, no replacements.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.keyboardChanged = { context.coordinator.field.keyboardChanged($0) }
        scroll.documentView = textView
        context.coordinator.textView = textView
        apply(to: textView, context: context)
        textView.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.field = self
        guard let textView = scroll.documentView as? HubMessageTextView else { return }
        apply(to: textView, context: context)
        // Only a text changed from outside (a send cleared it): what he types is already there.
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
            textView.didChangeText()
        }
        // The line he types stays in sight, after an edit or a caret move only: an update while
        // he scrolled up to reread leaves him there (turn 47).
        textView.keepCaretInSight()
        if takesKeyboard {
            textView.takeKeyboardWhenInWindow { [keyboardTaken] in
                // Told after this update, never during it.
                DispatchQueue.main.async { keyboardTaken() }
            }
        }
    }

    /// The field's height for a width: its text's lines, at least one and at most ``maxLines``,
    /// with the room above and under them.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard let textView = scroll.documentView as? HubMessageTextView else { return nil }
        let width = proposal.width ?? 240
        return CGSize(width: width, height: textView.height(proposedWidth: proposal.width, maxLines: maxLines))
    }

    /// The font, colors, insets and prompt the field draws with, the app's magnification
    /// applied. Each is set only when it changed: setting the color or the inset again redoes
    /// the layout and sent a long text back to its first line at every update (7 Oct
    /// 11:22).
    private func apply(to textView: HubMessageTextView, context: Context) {
        let size = GlobalFontMagnification.scaledSize(13, percent: context.environment.cmuxGlobalFontMagnificationPercent)
        let font = NSFont.systemFont(ofSize: size)
        if textView.font != font { textView.font = font }
        let textColor = NSColor(Color.traceText)
        if textView.textColor != textColor { textView.textColor = textColor }
        let caretColor = NSColor(Color.traceAccent)
        if textView.insertionPointColor != caretColor { textView.insertionPointColor = caretColor }
        let typing: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        if !NSDictionary(dictionary: textView.typingAttributes).isEqual(to: typing) { textView.typingAttributes = typing }
        let inset = NSSize(width: Self.horizontalInset, height: max(0, (HubComposer.controlSize - textView.lineHeight) / 2))
        if textView.textContainerInset != inset { textView.textContainerInset = inset }
        textView.placeholder = placeholder
        let placeholderColor = NSColor(Color.traceTertiary)
        if textView.placeholderColor != placeholderColor { textView.placeholderColor = placeholderColor }
        if textView.accessibilityLabel() != placeholder { textView.setAccessibilityLabel(placeholder) }
    }

    /// Carries what the person types to the binding, and turns Return into a send.
    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var field: HubMessageField
        weak var textView: HubMessageTextView?

        init(field: HubMessageField) {
            self.field = field
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if field.text != textView.string { field.text = textView.string }
            (textView as? HubMessageTextView)?.followCaret()
        }

        /// A caret move or a new selection: the view follows its moving end.
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? HubMessageTextView else { return }
            let old = (notification.userInfo?["NSOldSelectedCharacterRange"] as? NSValue)?.rangeValue
            textView.noteSelection(from: old)
            textView.followCaret()
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                // A composition being typed takes Escape for itself.
                guard !textView.hasMarkedText() else { return false }
                field.escape()
                return true
            }
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            // A composition being typed takes Return for itself.
            guard !textView.hasMarkedText() else { return false }
            // Shift-Return starts a line, as Option-Return does on its own.
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { return false }
            field.submit()
            return true
        }
    }
}

/// The scroll view around ``HubMessageTextView``: when SwiftUI gives it another height (the
/// field grows to its most lines), the line being typed stays in sight.
final class HubMessageScrollView: NSScrollView {
    override func tile() {
        super.tile()
        (documentView as? HubMessageTextView)?.keepCaretInSight()
    }

    /// He scrolls himself, with a mouse wheel: the view stops following the caret.
    override func scrollWheel(with event: NSEvent) {
        (documentView as? HubMessageTextView)?.followsCaret = false
        super.scrollWheel(with: event)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        // He scrolls himself, with a trackpad or the scroller: the same.
        NotificationCenter.default.addObserver(self, selector: #selector(liveScrollStarted), name: NSScrollView.willStartLiveScrollNotification, object: self)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    @objc private func liveScrollStarted() {
        (documentView as? HubMessageTextView)?.followsCaret = false
    }
}

/// The text view of ``HubMessageField``: it draws its prompt where the caret stands, says when
/// it gets and loses the keyboard, and works out how tall its lines are.
final class HubMessageTextView: NSTextView {
    /// What the empty field says, drawn on the caret's line.
    var placeholder: String = "" {
        didSet { if placeholder != oldValue { needsDisplay = true } }
    }
    var placeholderColor: NSColor = .tertiaryLabelColor {
        didSet { if placeholderColor != oldValue { needsDisplay = true } }
    }
    /// Told true when the view takes the keyboard, false when it lets it go.
    var keyboardChanged: (Bool) -> Void = { _ in }
    /// Whether the view takes the keyboard once it is in a window.
    private var owesKeyboard = false
    private var onKeyboardTaken: (() -> Void)?

    /// One line's height in the view's font.
    var lineHeight: CGFloat {
        guard let font, let layoutManager else { return 16 }
        return layoutManager.defaultLineHeight(for: font)
    }

    /// Where the caret's line stands, in the view's coordinates: the first line while the
    /// text is empty.
    var caretLineRect: CGRect {
        guard let layoutManager, let textContainer else { return .zero }
        layoutManager.ensureLayout(for: textContainer)
        var line = layoutManager.extraLineFragmentRect
        if line.isEmpty, layoutManager.numberOfGlyphs > 0 {
            line = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        }
        if line.isEmpty { line = CGRect(x: 0, y: 0, width: textContainer.size.width, height: lineHeight) }
        return line.offsetBy(dx: textContainerOrigin.x + textContainer.lineFragmentPadding, dy: textContainerOrigin.y)
    }

    /// Where the prompt is drawn, nil while there is text.
    var placeholderRect: CGRect? {
        guard string.isEmpty, !placeholder.isEmpty else { return nil }
        let line = caretLineRect
        return CGRect(x: line.minX, y: line.minY, width: max(0, bounds.width - line.minX - textContainerInset.width), height: line.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let rect = placeholderRect else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        NSAttributedString(string: placeholder, attributes: [
            .font: font ?? NSFont.systemFont(ofSize: 13),
            .foregroundColor: placeholderColor,
            .paragraphStyle: style,
        ]).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    override func didChangeText() {
        super.didChangeText()
        // The prompt comes and goes with the text.
        needsDisplay = true
    }

    /// The height answered to a width SwiftUI proposes. Besides the field's real width, SwiftUI
    /// proposes 0 and infinity on every layout, to learn how the row may stretch. Those probes
    /// are answered from the text as it is laid out now, and never lay it out again: at width
    /// 0 the live text went one letter a line, its view grew to thousands of points and the
    /// field scrolled there, blank, until something laid it out again (9 Oct).
    func height(proposedWidth: CGFloat?, maxLines: Int) -> CGFloat {
        guard let width = proposedWidth, width.isFinite, width - 2 * textContainerInset.width >= 2 * lineHeight else {
            return fittingHeight(maxLines: maxLines)
        }
        return fittingHeight(forWidth: width, maxLines: maxLines)
    }

    /// The height of the text as it is laid out now: its lines, at least one and at most
    /// `maxLines`, with the room above and under them. Changes nothing.
    func fittingHeight(maxLines: Int) -> CGFloat {
        guard let layoutManager, let textContainer else { return HubComposer.controlSize }
        layoutManager.ensureLayout(for: textContainer)
        let line = lineHeight
        return min(max(layoutManager.usedRect(for: textContainer).height, line), line * CGFloat(maxLines)) + 2 * textContainerInset.height
    }

    /// The height the field asks for at a width: its lines, at least one and at most
    /// `maxLines`, with the room above and under them.
    func fittingHeight(forWidth width: CGFloat, maxLines: Int) -> CGFloat {
        guard let textContainer else { return HubComposer.controlSize }
        let textWidth = max(1, width - 2 * textContainerInset.width)
        if abs(textContainer.size.width - textWidth) > 0.5 {
            textContainer.size = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
        }
        return fittingHeight(maxLines: maxLines)
    }

    /// Whether the view follows the caret: from an edit or a caret move until he scrolls himself.
    var followsCaret = false
    /// The end of the selection that moves: where the caret is for a backward selection too.
    private(set) var activeEnd = 0

    /// An edit or a caret move: the caret's line comes into sight, now and when the field
    /// takes its new height.
    func followCaret() {
        followsCaret = true
        keepCaretInSight()
    }

    /// Works out which end of the new selection moved, from the one before it.
    func noteSelection(from old: NSRange?) {
        let new = selectedRange()
        if new.length == 0 {
            activeEnd = new.location
        } else if let old, new.location != old.location, NSMaxRange(new) == NSMaxRange(old) {
            activeEnd = new.location
        } else {
            activeEnd = NSMaxRange(new)
        }
    }

    /// Brings the caret's line into sight while the view holds the keyboard and follows the
    /// caret, scrolling only as far as needed and never back to the top.
    func keepCaretInSight() {
        guard followsCaret, window?.firstResponder === self, !visibleRect.isEmpty else { return }
        let line = caretLine
        let visible = visibleRect
        guard line.minY < visible.minY - 0.5 || line.maxY > visible.maxY + 0.5 else { return }
        scrollToVisible(line.insetBy(dx: 0, dy: -textContainerInset.height))
    }

    /// The caret's line, in the view's coordinates: the line of the selection's moving end.
    var caretLine: CGRect {
        guard let layoutManager, let textContainer else { return .zero }
        layoutManager.ensureLayout(for: textContainer)
        let text = string as NSString
        let selection = selectedRange()
        // The moving end, kept only while it is an end of the selection.
        let location = activeEnd == selection.location || activeEnd == NSMaxRange(selection) ? activeEnd : NSMaxRange(selection)
        var line: CGRect
        if location >= text.length, !layoutManager.extraLineFragmentRect.isEmpty {
            line = layoutManager.extraLineFragmentRect
        } else if text.length > 0 {
            let glyph = layoutManager.glyphIndexForCharacter(at: min(location, text.length - 1))
            line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        } else {
            line = CGRect(x: 0, y: 0, width: textContainer.size.width, height: lineHeight)
        }
        return line.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    /// Takes the keyboard now when the view is in a window, else as soon as it is.
    func takeKeyboardWhenInWindow(then taken: @escaping () -> Void) {
        onKeyboardTaken = taken
        owesKeyboard = true
        takeOwedKeyboard()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takeOwedKeyboard()
    }

    private func takeOwedKeyboard() {
        guard owesKeyboard, let window else { return }
        owesKeyboard = false
        if window.firstResponder !== self { window.makeFirstResponder(self) }
        onKeyboardTaken?()
        onKeyboardTaken = nil
    }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { keyboardChanged(true) }
        return took
    }

    override func resignFirstResponder() -> Bool {
        let left = super.resignFirstResponder()
        if left { keyboardChanged(false) }
        return left
    }
}
