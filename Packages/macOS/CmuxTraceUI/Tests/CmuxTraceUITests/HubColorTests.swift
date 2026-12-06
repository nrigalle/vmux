import AppKit
import SwiftUI
import Testing
@testable import CmuxTraceUI

/// The ten identity colors of a team's members: who speaks, never how it is doing. Read from the
/// colors themselves, in both appearances, on every ground a member's name or initials sit on.
@MainActor
@Suite("Hub member colors")
struct HubColorTests {
    /// A color's red, green, blue and opacity in an appearance, each from 0 to 1.
    private func components(_ color: Color, _ appearance: NSAppearance) -> (red: Double, green: Double, blue: Double, alpha: Double) {
        var result = (red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        appearance.performAsCurrentDrawingAppearance {
            guard let resolved = NSColor(color).usingColorSpace(.sRGB) else { return }
            result = (Double(resolved.redComponent), Double(resolved.greenComponent), Double(resolved.blueComponent), Double(resolved.alphaComponent))
        }
        return result
    }

    /// A color laid over an opaque ground.
    private func over(_ top: (red: Double, green: Double, blue: Double, alpha: Double), _ ground: (red: Double, green: Double, blue: Double, alpha: Double)) -> (red: Double, green: Double, blue: Double, alpha: Double) {
        func mix(_ a: Double, _ b: Double) -> Double { top.alpha * a + (1 - top.alpha) * b }
        return (mix(top.red, ground.red), mix(top.green, ground.green), mix(top.blue, ground.blue), 1)
    }

    /// The relative luminance the contrast of two colors is worked out from.
    private func luminance(_ color: (red: Double, green: Double, blue: Double, alpha: Double)) -> Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }

    private func contrast(_ a: (red: Double, green: Double, blue: Double, alpha: Double), _ b: (red: Double, green: Double, blue: Double, alpha: Double)) -> Double {
        let (first, second) = (luminance(a), luminance(b))
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    private func hex(_ color: (red: Double, green: Double, blue: Double, alpha: Double)) -> UInt32 {
        UInt32((color.red * 255).rounded()) << 16 | UInt32((color.green * 255).rounded()) << 8 | UInt32((color.blue * 255).rounded())
    }

    private var appearances: [NSAppearance] {
        [NSAppearance.Name.darkAqua, .aqua].compactMap(NSAppearance.init(named:))
    }

    @Test func tenMembersHaveTenColorsAndTheEleventhTakesTheFirstAgain() throws {
        #expect(Color.memberColorCount == 10)
        for appearance in appearances {
            let colors = (0..<10).map { hex(components(Color.traceMember($0), appearance)) }
            #expect(Set(colors).count == 10)
            #expect(hex(components(Color.traceMember(10), appearance)) == colors[0])
            #expect(hex(components(Color.traceMember(13), appearance)) == colors[3])
        }
    }

    @Test func theFirstFiveAreTheApprovedDesigns() throws {
        let dark = try #require(NSAppearance(named: .darkAqua))
        let light = try #require(NSAppearance(named: .aqua))
        #expect((0..<5).map { hex(components(Color.traceMember($0), dark)) } == [0xD1B9FF, 0x6FDCDB, 0xF9ADD0, 0xBCDC83, 0xFEB391])
        #expect((0..<5).map { hex(components(Color.traceMember($0), light)) } == [0x623E96, 0x006465, 0x8A2B60, 0x495E16, 0x853E19])
    }

    @Test func everyColorReadsAtFourAndAHalfToOneWhereverANameOrInitialsSit() {
        var weak: [String] = []
        for appearance in appearances {
            let surface = components(Color.traceSurface, appearance)
            // A row under the pointer: the hover color at 35 % over the surface.
            var hover = components(Color.traceHover, appearance)
            hover.alpha = 0.35
            for index in 0..<Color.memberColorCount {
                let color = components(Color.traceMember(index), appearance)
                let grounds = [
                    "the hub's surface": surface,
                    "a bubble or the pinned row": components(Color.traceControl, appearance),
                    "a row under the pointer": over(hover, surface),
                    "its own disc": over(components(Color.traceMemberTint(index), appearance), surface),
                    "its disc on the Details page": components(Color.traceMemberDiscOnCanvas(index), appearance),
                    // The initials of a hire on its way in, in a ring without a ground.
                    "the Details page itself": components(Color.traceCanvas, appearance)
                ]
                for (name, ground) in grounds where contrast(color, ground) < 4.5 {
                    weak.append("color \(index) on \(name), \(appearance.name.rawValue): \(String(format: "%.2f", contrast(color, ground)))")
                }
            }
        }
        #expect(weak.isEmpty, "\(weak.sorted().joined(separator: "\n"))")
    }

    @Test func noMemberColorIsAStateColor() {
        // Not the blue of what is for the person, nor the amber, green and red of states.
        for appearance in appearances {
            let states = [Color.traceAccent, .traceAttention, .traceSuccess, .traceError].map { hex(components($0, appearance)) }
            for index in 0..<Color.memberColorCount {
                #expect(!states.contains(hex(components(Color.traceMember(index), appearance))))
            }
        }
    }
}
