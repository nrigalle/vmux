extension InterpolationContext {
    /// Operators in the order they are looked for; each needs one space on both sides.
    private static let operators = ["!contains", "contains", ">=", "<=", "!=", "==", ">", "<"]
    /// Bare values that read as false, compared trimmed and lowercased.
    private static let falsyValues: Set<String> = ["", "false", "0", "null", "undefined", "no"]

    /// Evaluates a condition block's expression; never fails, a malformed expression is just false or true.
    ///
    /// The expression is interpolated strictly, then split at the first ` op ` found, trying operators
    /// in a fixed order (`!contains`, `contains`, `>=`, `<=`, `!=`, `==`, `>`, `<`). Operands are trimmed
    /// and lose one pair of matching quotes. `==`, `!=` and `contains` compare text exactly; `>`, `<`,
    /// `>=`, `<=` compare JavaScript numbers, so a non-numeric side makes them false. Without an
    /// operator the value is true unless it is blank, `false`, `0`, `null`, `undefined` or `no`.
    public func evaluateCondition(_ expression: String) -> Bool {
        let resolved = interpolate(expression)
        for op in Self.operators {
            let token = " \(op) "
            guard let offset = resolved.utf16Offset(of: token) else { continue }
            let left = unquote(resolved.utf16Slice(from: 0, to: offset))
            let right = unquote(resolved.utf16Slice(from: offset + token.utf16Length))
            switch op {
            case "==": return left.utf16Equals(right)
            case "!=": return !left.utf16Equals(right)
            case "contains": return left.utf16Contains(right)
            case "!contains": return !left.utf16Contains(right)
            case ">": return number(left) > number(right)
            case "<": return number(left) < number(right)
            case ">=": return number(left) >= number(right)
            default: return number(left) <= number(right)
            }
        }
        return !Self.falsyValues.contains(resolved.javaScriptTrimmed.lowercased())
    }

    /// Names referenced as `${vars.NAME}` in `template`, spaces inside the braces allowed; each once.
    public func referencedVariables(in template: String) -> [String] {
        var names: [String] = []
        let scalars = Array(template.unicodeScalars)
        var index = 0
        while index + 1 < scalars.count {
            defer { index += 1 }
            guard scalars[index] == "$", scalars[index + 1] == "{",
                  let close = scalars[(index + 2)...].firstIndex(of: "}")
            else { continue }
            let body = String(String.UnicodeScalarView(scalars[(index + 2)..<close]))
            let leading = body.unicodeScalars.prefix { $0.isJavaScriptWhitespace }.count
            let trailing = body.unicodeScalars.reversed().prefix { $0.isJavaScriptWhitespace }.count
            guard leading + trailing < body.unicodeScalars.count else { continue }
            let core = String(String.UnicodeScalarView(body.unicodeScalars.dropFirst(leading).dropLast(trailing)))
            guard core.hasPrefix("vars."), case let name = String(core.dropFirst(5)), name.isIdentifier, !names.contains(name) else { continue }
            names.append(name)
        }
        return names
    }

    private func unquote(_ text: String) -> String {
        let trimmed = text.javaScriptTrimmed
        let units = Array(trimmed.utf16)
        guard units.count >= 2, let first = units.first, first == units.last, first == 0x22 || first == 0x27 else { return trimmed }
        return trimmed.utf16Slice(from: 1, to: units.count - 1)
    }

    /// `Number(text)` kept only when finite.
    private func number(_ text: String) -> Double {
        let value = Double(javaScript: text)
        return value.isFinite ? value : .nan
    }
}
