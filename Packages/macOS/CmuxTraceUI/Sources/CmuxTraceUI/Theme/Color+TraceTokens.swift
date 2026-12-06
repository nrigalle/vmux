internal import AppKit
import SwiftUI

/// The color tokens of the Trace pages: cmux's blue and black, each with a light-appearance counterpart.
///
/// Fills drawn inside the sidebar are translucent so cmux's own sidebar material and tint show through;
/// only text and state colors are opaque.
extension Color {
    /// Primary text.
    static let traceText = Color(dark: 0xF5F5F7, light: 0x15171A)
    /// Second-line text.
    static let traceSecondary = Color(dark: 0xB8BDC7, light: 0x525966)
    /// Captions, dates, section headers; still at least 4.5:1 on every surface.
    static let traceTertiary = Color(dark: 0xA3A9B4, light: 0x5F6673)
    /// cmux blue for interaction: focus, selection outlines, links, the usage track.
    static let traceAccent = Color(dark: 0x70B7FF, light: 0x0057A8)
    /// Blue text: pinned marks and toggled buttons.
    static let traceAccentText = Color(dark: 0x70B7FF, light: 0x0057A8)
    /// Fill of primary buttons and badges; white text on it reaches 6.6:1.
    static let tracePrimaryFill = Color(dark: 0x005BB5, light: 0x005BB5)
    /// Primary fill under the pointer.
    static let tracePrimaryHover = Color(dark: 0x004F9E, light: 0x004F9E)
    /// Selected row background.
    static let traceSelection = Color(dark: 0x173B63, light: 0xDCEBFF)
    /// Controls: popup buttons, toggles, segmented track.
    static let traceControl = Color(dark: 0x30343B, light: 0xE5E9EF)
    /// Controls and rows under the pointer.
    static let traceHover = Color(dark: 0x3A3F47, light: 0xDADFE6)
    /// Selected segment.
    static let traceSegment = Color(dark: 0x4A505A, light: 0xFFFFFF)
    /// Text field background.
    static let traceField = Color(dark: 0x16181C, light: 0xFFFFFF)
    /// Hairlines.
    static let traceSeparator = Color(dark: 0x383C44, light: 0xCDD2DA)
    /// Usage track background.
    static let traceTrack = Color(dark: 0x30343B, light: 0xE5E9EF)
    /// Agent working.
    static let traceRunning = Color(dark: 0x70B7FF, light: 0x0057A8)
    /// Step done.
    static let traceSuccess = Color(dark: 0x71D69B, light: 0x176B3A)
    /// Judge deciding.
    static let traceJudging = Color(dark: 0xC7AAFF, light: 0x6C35AD)
    /// Needs you: a question, a permission, an approval, a problem to fix. The only amber.
    static let traceAttention = Color(dark: 0xF4C16A, light: 0x805000)
    /// Failed.
    static let traceError = Color(dark: 0xFF9292, light: 0xB1252C)
    /// Idle rings, empty glyphs, stopped steps.
    static let traceMuted = Color(dark: 0x8C939E, light: 0x98A0AB)
    /// Token counts on the session dashboard.
    static let traceTeal = Color(dark: 0x6AC4DC, light: 0x1E7F91)
    /// Background of the pages that replace the terminals: Workflows and the session dashboard.
    static let traceCanvas = Color(dark: 0x101114, light: 0xFFFFFF)
    /// Cards and nodes on those pages.
    static let traceSurface = Color(dark: 0x24262B, light: 0xF6F7F9)

    /// A color that follows the effective appearance.
    /// - Parameters:
    ///   - dark: RGB value in dark appearances.
    ///   - light: RGB value in light appearances.
    ///   - darkAlpha: Opacity in dark appearances.
    ///   - lightAlpha: Opacity in light appearances.
    init(dark: UInt32, light: UInt32, darkAlpha: CGFloat = 1, lightAlpha: CGFloat = 1) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let value = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: isDark ? darkAlpha : lightAlpha
            )
        })
    }
}
