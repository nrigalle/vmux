import AppKit
import SwiftMath

/// LaTeX formulas drawn natively, once each (agreed plan, item 57). A formula is typeset by
/// SwiftMath into a template image: the view that shows it gives it the text's color, so one
/// image serves both appearances and both bubble colors.
@MainActor
enum HubMath {
    /// A formula as drawn: its image, and how far it reaches above and under the baseline.
    struct Formula {
        let image: NSImage
        let ascent: CGFloat
        let descent: CGFloat
    }

    /// What identifies a drawn formula.
    private struct Key: Hashable {
        let latex: String
        let size: CGFloat
        let isDisplay: Bool
    }

    /// The formulas already tried, nil for the ones that do not typeset. Emptied when it holds
    /// too many.
    private static var formulas: [Key: Formula?] = [:]
    private static let formulasKept = 600

    /// A formula typeset at a text size, nil when its LaTeX does not read: the caller then
    /// shows its source as written.
    /// - Parameters:
    ///   - size: The size of the words around it, in points.
    ///   - isDisplay: On lines of its own (large operators, limits above and under), else in a line.
    static func formula(_ latex: String, size: CGFloat, isDisplay: Bool) -> Formula? {
        let key = Key(latex: latex, size: size, isDisplay: isDisplay)
        if let known = formulas[key] { return known }
        let drawn = typeset(latex, size: size, isDisplay: isDisplay)
        if formulas.count >= formulasKept { formulas.removeAll(keepingCapacity: true) }
        formulas[key] = .some(drawn)
        return drawn
    }

    /// Typesets a formula in black, as a template image.
    private static func typeset(_ latex: String, size: CGFloat, isDisplay: Bool) -> Formula? {
        var math = MathImage(latex: latex, fontSize: size, textColor: .black, labelMode: isDisplay ? .display : .text, textAlignment: .left)
        let (error, image, layout) = math.asImage()
        guard error == nil, let image, let layout, image.size.width > 0, image.size.height > 0 else { return nil }
        image.isTemplate = true
        return Formula(image: image, ascent: layout.ascent, descent: layout.descent)
    }
}
