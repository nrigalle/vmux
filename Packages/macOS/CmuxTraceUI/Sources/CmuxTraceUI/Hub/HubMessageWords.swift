import Foundation
import SwiftUI

/// A message's words as a bubble sets them: as written, line breaks and blank lines kept, with
/// code set apart in a monospaced face. Code is what agents put between backticks: a span on
/// one line between single backticks, or a block between two lines that start with three. The
/// backticks themselves are left out. Nothing else is read as markup: stars, underscores,
/// backslashes and brackets stay as typed, so paths, globs and commands read exactly.
enum HubMessageWords {
    /// A run of a message: plain words, or code.
    struct Segment: Equatable {
        let text: String
        let isCode: Bool
    }

    /// The message cut into plain and code runs, in order. Anything not paired (a lone
    /// backtick, a fence never closed, a span over a line break) stays plain, as written.
    static func segments(of text: String) -> [Segment] {
        var result: [Segment] = []
        var plain = ""
        func flushPlain() {
            if !plain.isEmpty { result.append(Segment(text: plain, isCode: false)) }
            plain = ""
        }
        let lines = text.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let line = lines[index]
            // A fenced block: from a line that starts with ``` to the next such line.
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```"),
               let close = lines[(index + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }) {
                let code = lines[(index + 1)..<close].joined(separator: "\n")
                flushPlain()
                if !code.isEmpty { result.append(Segment(text: code, isCode: true)) }
                index = close + 1
                // The line break after the block belongs to the words that follow it.
                if index < lines.count { plain = "\n" }
                continue
            }
            for segment in inlineSegments(of: line) {
                if segment.isCode {
                    flushPlain()
                    result.append(segment)
                } else {
                    plain += segment.text
                }
            }
            if index < lines.count - 1 {
                // The line break before a block is the words' own.
                plain += "\n"
            }
            index += 1
        }
        flushPlain()
        return result
    }

    /// The spans of one line: code between pairs of single backticks, plain around them.
    private static func inlineSegments(of line: String) -> [Segment] {
        var result: [Segment] = []
        var rest = Substring(line)
        var plain = ""
        while let open = rest.firstIndex(of: "`") {
            let afterOpen = rest.index(after: open)
            guard let close = rest[afterOpen...].firstIndex(of: "`"), close > afterOpen else {
                break
            }
            plain += rest[..<open]
            if !plain.isEmpty { result.append(Segment(text: plain, isCode: false)) }
            plain = ""
            result.append(Segment(text: String(rest[afterOpen..<close]), isCode: true))
            rest = rest[rest.index(after: close)...]
        }
        plain += rest
        if !plain.isEmpty { result.append(Segment(text: plain, isCode: false)) }
        return result
    }

    /// The message as styled text: code in a monospaced face of the size given, on a faint
    /// ground of its own.
    /// - Parameters:
    ///   - size: The size of the words, in points, the app's magnification applied.
    ///   - codeGround: The ground under code.
    static func attributed(_ text: String, size: CGFloat, codeGround: Color) -> AttributedString {
        var result = AttributedString()
        for segment in segments(of: text) {
            var run = AttributedString(segment.text)
            if segment.isCode {
                run.font = .system(size: size - 1, design: .monospaced)
                run.backgroundColor = codeGround
            }
            result += run
        }
        return result
    }
}
